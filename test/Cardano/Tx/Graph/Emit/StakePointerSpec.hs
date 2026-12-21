{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.Tx.Graph.Emit.StakePointerSpec
Description : An address with a pointer stake reference is told from one with none (issue 126).
License     : Apache-2.0

One transaction pays outputs at the same script with every kind of stake
reference: none, a key credential, a script credential and three pointers.
Two outputs pay the same pointer address.

What an address must show is not typed into the specification. The
transaction is serialised and decoded again by the ledger, and the stake
reference of each output is read from the decoded addresses: the numbers of
a pointer are the ledger's. The graph is read back from the Turtle the
emitter writes.
-}
module Cardano.Tx.Graph.Emit.StakePointerSpec (
    spec,
    stakeTx,
    Reference (..),
    ledgerAddresses,
    addrView,
) where

import Control.Monad (forM_)
import Data.Either (rights)
import Data.Foldable (toList)
import Data.List (sort)
import Data.Map.Strict qualified as Map
import Data.Maybe (mapMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((^.))
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldSatisfy)

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (addrTxOutL)
import Cardano.Ledger.BaseTypes (CertIx (..), TxIx (..))
import Cardano.Ledger.Binary (natVersion, serialize')
import Cardano.Ledger.Credential (
    Credential (..),
    Ptr (..),
    SlotNo32 (..),
    StakeReference (..),
 )
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (KeyHash (..))

import Cardano.Tx.Build (output, spend)
import Cardano.Tx.Decode (ConwayTx, decodeBech32Address, decodeConwayTxInput)
import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
 )

import Cardano.Tx.Graph.Emit.AssetClassPartsSpec (hexOf)
import Cardano.Tx.Graph.Emit.PlutusDataFixtures (
    Index,
    cardano,
    indexOf,
    objectsOf,
    rdfType,
    xsdInteger,
 )
import Cardano.Tx.Graph.Emit.PlutusDataStructureSpec (declaredIn, vocabularyTriples)
import Cardano.Tx.Graph.Emit.RedeemerFixtures (emittedWith)
import Cardano.Tx.Graph.Emit.StakePointerFixtures
import Fixtures.TxGraph.Helpers (TxBuilder (..), mkTx, stubTxIn)

import Data.ByteString qualified as BS

----------------------------------------------------------------------
-- The transaction, and what the ledger says its addresses are
----------------------------------------------------------------------

-- | The stake reference of an address, as the specification compares it.
data Reference
    = NoReference
    | Credential Text
    | Pointer Integer Integer Integer
    deriving stock (Eq, Ord, Show)

{- | Outputs at the state script with every stake reference, a pointer
address paid twice, and a pointer address of another script.
-}
payments :: [Addr]
payments =
    [ addressAt stateScript StakeRefNull
    , addressAt stateScript keyStake
    , addressAt stateScript scriptStake
    , addressAt stateScript pointerA
    , addressAt stateScript pointerB
    , addressAt stateScript pointerC
    , addressAt stateScript pointerA
    , addressAt checkpointScript pointerA
    , addressAt checkpointScript StakeRefNull
    ]

-- | The transaction paying them, serialised and decoded again by the ledger.
stakeTx :: ConwayTx
stakeTx =
    either (error . show) id . decodeConwayTxInput . serialize' (natVersion @11) $
        mkTx . TxBuilder $ do
            _ <- spend (stubTxIn 1)
            mapM_ (output . outputAt) payments

{- | The addresses of the outputs of a transaction as the ledger holds them:
the hex of the payment script and the stake reference.
-}
ledgerAddresses :: ConwayTx -> [(Text, Reference)]
ledgerAddresses tx =
    [ addrView (out ^. addrTxOutL)
    | out <- toList (tx ^. bodyTxL . outputsTxBodyL)
    ]

{- | The payment script and the stake reference of an address, as the ledger
holds them.
-}
addrView :: Addr -> (Text, Reference)
addrView (Addr _ payment stakeRef) = (hexOf (scriptBytes payment), referenceOf stakeRef)
  where
    scriptBytes = \case
        ScriptHashObj (ScriptHash h) -> hashToBytes h
        KeyHashObj (KeyHash h) -> hashToBytes h
    referenceOf = \case
        StakeRefNull -> NoReference
        StakeRefBase (KeyHashObj (KeyHash h)) -> Credential (hexOf (hashToBytes h))
        StakeRefBase (ScriptHashObj (ScriptHash h)) -> Credential (hexOf (hashToBytes h))
        StakeRefPtr (Ptr (SlotNo32 s) (TxIx t) (CertIx c)) ->
            Pointer (toInteger s) (toInteger t) (toInteger c)
addrView (AddrBootstrap _) = error "a Byron address is not paid by this transaction"

----------------------------------------------------------------------
-- Reading the graph
----------------------------------------------------------------------

addressNodes :: Index -> [Term]
addressNodes index =
    [s | (s, props) <- Map.toList index, (rdfType, cardano "Address") `elem` props]

-- | The only object of a subject along a predicate, or a failure.
only :: (Show a) => String -> [a] -> IO a
only what = \case
    [x] -> pure x
    other -> expectationFailure (what <> ": " <> show other) >> fail what

-- | The lexical form of a literal and its datatype.
literalOfTerm :: Term -> Maybe Literal
literalOfTerm = \case
    Lit l -> Just l
    _ -> Nothing

-- | The bytes of the identifier a credential node leads to.
identifierHex :: Index -> Term -> IO Text
identifierHex index credential = do
    identifier <- only "identifiers" (objectsOf index credential (cardano "hasIdentifier"))
    lit <- only "bytes" (mapMaybe literalOfTerm (objectsOf index identifier (cardano "bytesHex")))
    pure (literalLexical lit)

-- | An integer literal: its value, the datatype being @xsd:integer@.
integerOf :: Term -> IO Integer
integerOf term = case literalOfTerm term of
    Just l -> do
        literalDatatype l `shouldBe` xsdInteger
        pure (read (Text.unpack (literalLexical l)))
    Nothing -> expectationFailure ("not a literal: " <> show term) >> fail "integer"

{- | What the graph says of an address: the payment script and the stake
reference, read along the edges under test.
-}
graphAddress :: Index -> Term -> IO (Text, Reference)
graphAddress index address = do
    payment <- only "payment credentials" (objectsOf index address (cardano "hasPaymentCredential"))
    paymentHex <- identifierHex index payment
    let credentials = objectsOf index address (cardano "hasStakeCredential")
        pointers = objectsOf index address (cardano "hasStakePointer")
    reference <- case (credentials, pointers) of
        ([], []) -> pure NoReference
        ([credential], []) -> Credential <$> identifierHex index credential
        ([], [pointer]) -> do
            objectsOf index pointer rdfType `shouldBe` [cardano "StakePointer"]
            s <- only "slots" (objectsOf index pointer (cardano "pointerSlot")) >>= integerOf
            t <-
                only "transaction indexes" (objectsOf index pointer (cardano "pointerTransactionIndex"))
                    >>= integerOf
            c <-
                only "certificate indexes" (objectsOf index pointer (cardano "pointerCertificateIndex"))
                    >>= integerOf
            pure (Pointer s t c)
        other -> expectationFailure ("stake edges of one address: " <> show other) >> fail "edges"
    pure (paymentHex, reference)

----------------------------------------------------------------------
-- The specification
----------------------------------------------------------------------

spec :: Spec
spec = describe "stake pointer (issue 126)" $ do
    let ledger = ledgerAddresses stakeTx

    describe "the transaction" $
        it "pays the same script every kind of stake reference, several pointers, and one pointer twice" $ do
            let stateRefs = [r | (p, r) <- ledger, p == Text.pack stateScriptHex]
            length ledger `shouldBe` length payments
            length [() | Pointer{} <- stateRefs] `shouldBe` 4
            Set.size (Set.fromList [r | r@Pointer{} <- stateRefs]) `shouldBe` 3
            length [() | Credential{} <- stateRefs] `shouldBe` 2
            NoReference `elem` stateRefs `shouldBe` True

    describe "pointer-emitted" $ do
        it "every address of the transaction shows the stake reference the ledger holds, one edge for a credential or a pointer, none for no reference" $ do
            triples <- emittedWith [] Map.empty stakeTx
            let index = indexOf triples
            shown <- mapM (graphAddress index) (addressNodes index)
            sort shown `shouldBe` sort (Set.toList (Set.fromList ledger))

        it "each address node binds its own bech32 to its own stake reference: the numbers of a pointer are those of the address the bech32 names" $ do
            triples <- emittedWith [] Map.empty stakeTx
            let index = indexOf triples
                bech32Of address =
                    only "bech32 literals" $
                        [ literalLexical l
                        | o <- objectsOf index address (cardano "bech32")
                        , Just l <- [literalOfTerm o]
                        ]
            bound <-
                mapM
                    ( \address -> do
                        b <- bech32Of address
                        view <- graphAddress index address
                        pure (b, view)
                    )
                    (addressNodes index)
            -- what the ledger says of the address a bech32 is, from its serialised bytes
            let agrees (b, view) = Right view == fmap addrView (decodeBech32Address b)
                pointerOnes = [t | t@(_, (_, Pointer{})) <- bound]
            length bound `shouldBe` Set.size (Set.fromList ledger)
            filter (not . agrees) bound `shouldBe` []
            -- the control: two pointer addresses of one script exchange all three numbers
            let ((b1, (p1, r1)), (b2, (p2, r2))) = case [t | t@(_, (p, Pointer{})) <- pointerOnes, p == Text.pack stateScriptHex] of
                    (x : y : _) -> (x, y)
                    other -> error ("pointer addresses of the state script: " <> show (length other))
                swapped =
                    [ if b == b1 then (b, (p1, r2)) else if b == b2 then (b, (p2, r1)) else (b, v)
                    | (b, v) <- bound
                    ]
            r1 `shouldSatisfy` (/= r2)
            sort (map fst (filter (not . agrees) swapped)) `shouldBe` sort [b1, b2]

        it "a pointer address has one edge to a pointer node, which is not shared with another pointer address" $ do
            triples <- emittedWith [] Map.empty stakeTx
            let index = indexOf triples
                pointerEdges = [o | Triple _ p o <- triples, p == cardano "hasStakePointer"]
                pointerAddresses = Set.fromList [a | a@(_, Pointer{}) <- ledger]
            -- the address paid twice is one node: one edge for each address
            length pointerEdges `shouldBe` Set.size pointerAddresses
            Set.size (Set.fromList pointerEdges) `shouldBe` length pointerEdges
            [s | (s, props) <- Map.toList index, (rdfType, cardano "StakePointer") `elem` props]
                `shouldSatisfy` ((== length pointerEdges) . length)

        it "no address has a credential edge and a pointer edge, and an address with neither has no stake reference" $ do
            triples <- emittedWith [] Map.empty stakeTx
            let index = indexOf triples
            forM_ (addressNodes index) $ \address ->
                ( not (null (objectsOf index address (cardano "hasStakeCredential")))
                , not (null (objectsOf index address (cardano "hasStakePointer")))
                )
                    `shouldSatisfy` (/= (True, True))
            let bare =
                    [ ()
                    | a <- addressNodes index
                    , null (objectsOf index a (cardano "hasStakeCredential"))
                    , null (objectsOf index a (cardano "hasStakePointer"))
                    ]
            length bare `shouldBe` length (Set.fromList [a | a@(_, NoReference) <- ledger])

    describe "bech32-stays" $
        it "the bech32 of an address is its full address: each literal decodes to an address of the transaction, and a pointer address and a no-stake address of the same script give different literals" $ do
            triples <- emittedWith [] Map.empty stakeTx
            let index = indexOf triples
                shown =
                    [ literalLexical l
                    | a <- addressNodes index
                    , o <- objectsOf index a (cardano "bech32")
                    , Just l <- [literalOfTerm o]
                    ]
                decoded = map decodeBech32Address shown
                -- the addresses of the transaction as the ledger holds them
                held =
                    Set.fromList
                        [ addr
                        | out <- toList (stakeTx ^. bodyTxL . outputsTxBodyL)
                        , let addr = out ^. addrTxOutL
                        ]
            Set.fromList (rights decoded) `shouldBe` held
            length [() | Left _ <- decoded] `shouldBe` 0
            -- one literal for each address, and a pointer is not no stake reference
            length shown `shouldBe` Set.size held
            Set.size (Set.fromList shown) `shouldBe` length shown
            held `shouldSatisfy` Set.member (addressAt stateScript pointerA)
            held `shouldSatisfy` Set.member (addressAt stateScript StakeRefNull)

    describe "nothing-removed" $
        it "an address node holds the triples it held before and the pointer edge, and nothing else" $ do
            triples <- emittedWith [] Map.empty stakeTx
            let index = indexOf triples
            forM_ (addressNodes index) $ \address -> do
                let predicates = Set.fromList (map fst (Map.findWithDefault [] address index))
                    before =
                        Set.fromList
                            [ rdfType
                            , cardano "bech32"
                            , cardano "network"
                            , cardano "hasPaymentCredential"
                            ]
                    added =
                        Set.fromList
                            [ cardano "hasStakeCredential"
                            , cardano "hasStakePointer"
                            , cardano "addressBytesHex"
                            ]
                before `Set.isSubsetOf` predicates `shouldBe` True
                (predicates `Set.difference` before) `Set.isSubsetOf` added `shouldBe` True

    describe "vocabulary-declared" $ do
        it "every new term is declared with a label and a comment on parsed triples" $ do
            vocabulary <- TextEncoding.decodeUtf8 <$> BS.readFile "vocab/cardano/transactions.ttl"
            forM_
                [ "StakePointer"
                , "hasStakePointer"
                , "pointerSlot"
                , "pointerTransactionIndex"
                , "pointerCertificateIndex"
                ]
                $ \term ->
                    (term, declaredIn (vocabularyTriples vocabulary) term) `shouldBe` (term, True)

        it "the terms the graph uses for a pointer are the declared ones, and no others" $ do
            vocabulary <- TextEncoding.decodeUtf8 <$> BS.readFile "vocab/cardano/transactions.ttl"
            triples <- emittedWith [] Map.empty stakeTx
            let declared = vocabularyTriples vocabulary
                pointers = [o | Triple _ p o <- triples, p == cardano "hasStakePointer"]
                local term = case term of
                    Iri iri -> Text.stripPrefix cardanoNamespace iri
                    _ -> Nothing
                used =
                    Set.fromList . mapMaybe local $
                        [cardano "hasStakePointer" | not (null pointers)]
                            <> concat
                                [ [p] <> [o | p == rdfType]
                                | Triple s p o <- triples
                                , s `elem` pointers
                                ]
            -- the edge, the class of the node and its three numbers
            used
                `shouldBe` Set.fromList
                    [ "hasStakePointer"
                    , "StakePointer"
                    , "pointerSlot"
                    , "pointerTransactionIndex"
                    , "pointerCertificateIndex"
                    ]
            forM_ (Set.toList used) $ \term ->
                (term, declaredIn declared term) `shouldBe` (term, True)
  where
    cardanoNamespace = "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#"
