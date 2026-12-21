{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.Tx.Graph.Emit.RedeemerLinkTypeSpec
Description : Redeemers are linked to what they drive and typed by the package's blueprints (issue 123).
License     : Apache-2.0

Every transaction below is built with the transaction DSL, which gives each
redeemer the index the ledger assigns, and the expected target of a
redeemer is obtained from the ledger's own values: the sorted inputs, the
sorted reward accounts, the policy of the mint, the position in the list of
certificates. The graph is read back without looking at the emitter: the
redeemer node, the one edge it must have, and the node that edge reaches.
-}
module Cardano.Tx.Graph.Emit.RedeemerLinkTypeSpec (spec) where

import Control.Monad (forM_, unless, void)
import Data.ByteString qualified as BS
import Data.List (sortOn)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding
import Lens.Micro ((^.))
import PlutusCore.Data qualified as PLC
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldSatisfy)

import Cardano.Ledger.Address (Withdrawals (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, withdrawalsTxBodyL)
import Cardano.Ledger.BaseTypes (StrictMaybe (SNothing))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway.Governance (Vote (VoteYes), Voter (DRepVoter))
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Credential (Credential (ScriptHashObj))
import Cardano.Ledger.Mary.Value (AssetName (..), PolicyID (..))

import Cardano.Tx.Build (
    CertWitness (ScriptCert),
    ProposalWitness (NoProposalScript),
    certify,
    mint,
    output,
    propose,
    spendScript,
    vote,
    withdrawScript,
 )
import Cardano.Tx.Decode (ConwayTx)
import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    readTurtleGraph,
    renderRefusal,
 )

import Cardano.Tx.Graph.Emit.PlutusDataFixtures (
    Index,
    cardano,
    indexOf,
    objectOf,
    objectsOf,
    rdfType,
 )
import Cardano.Tx.Graph.Emit.PlutusDataStructureSpec (
    declaredIn,
    readTree,
    treeOf,
    vocabularyTriples,
 )
import Cardano.Tx.Graph.Emit.RedeemerFixtures
import Cardano.Tx.Graph.Rules.Load.Types (
    EntityDecl (..),
    EntityIdentifier (..),
    LeafType (Policy),
 )
import Fixtures.TxGraph.Helpers (
    TxBuilder (..),
    mkTx,
    stubTreasuryWithdrawalProposal,
 )

----------------------------------------------------------------------
-- Reading the graph
----------------------------------------------------------------------

orFail :: Either String a -> IO a
orFail = either (\e -> expectationFailure e >> fail e) pure

-- | The lexical forms of the literals a node has along a cardano: predicate.
literalsOf :: Index -> Term -> Text -> [Text]
literalsOf index node name =
    [ literalLexical l
    | (p, Lit l) <- Map.findWithDefault [] node index
    , p == cardano name
    ]

-- | The transaction node of a graph.
transactionNode :: Index -> IO Term
transactionNode index =
    case [ s
         | (s, ps) <- Map.toList index
         , (p, o) <- ps
         , p == rdfType
         , o == cardano "Transaction"
         ] of
        [t] -> pure t
        ts -> expectationFailure ("transactions: " <> show ts) >> fail "transactions"

-- | The redeemer node of a purpose and an index.
redeemerAt :: [RedeemerNode] -> Text -> Integer -> IO RedeemerNode
redeemerAt nodes purpose ix =
    case [n | n <- nodes, rnPurpose n == purpose, rnIndex n == ix] of
        [n] -> pure n
        ns ->
            expectationFailure
                ( "redeemers of "
                    <> Text.unpack purpose
                    <> " "
                    <> show ix
                    <> ": "
                    <> show (length ns)
                )
                >> fail "redeemer"

-- | The only node a redeemer links to.
linkOf :: RedeemerNode -> IO Term
linkOf node = case rnLinks node of
    [target] -> pure target
    targets ->
        expectationFailure
            ( show (rnPurpose node, rnIndex node)
                <> " has "
                <> show (length targets)
                <> " redeemerFor edges"
            )
            >> fail "link"

-- | The nodes a transaction lists along an edge, and the nodes below them along another.
listed :: Index -> Term -> Text -> [Term]
listed index tx edge = objectsOf index tx (cardano edge)

shortHex :: Int -> Text
shortHex = Text.pack . hexOfTxId

----------------------------------------------------------------------
-- The transactions
----------------------------------------------------------------------

-- | Inputs written in an order the ledger does not keep: tag, output index.
spends :: [(Int, Integer)]
spends = [(3, 0), (1, 0), (2, 1)]

spendTx :: ConwayTx
spendTx = mkTx . TxBuilder $ do
    forM_ spends $ \(tag, ix) ->
        void (spendScript (scriptInput tag ix) (Raw (PLC.I (fromIntegral tag))))
    void (output (scriptOutputOf (scriptHashOf 9)))

-- | Reward accounts written in an order the ledger does not keep.
withdrawals :: [Int]
withdrawals = [9, 4, 6]

withdrawTx :: ConwayTx
withdrawTx = mkTx . TxBuilder $
    forM_ withdrawals $ \n ->
        withdrawScript (scriptAccount n) (Coin 1) (Raw (PLC.I (fromIntegral n)))

-- | The scripts of the certificates, in the order written.
certified :: [Int]
certified = [7, 3, 5]

certTx :: ConwayTx
certTx = mkTx . TxBuilder $
    forM_ certified $ \n ->
        certify (scriptDelegation n) (ScriptCert (Raw (PLC.I (fromIntegral n))))

proposalTx :: ConwayTx
proposalTx =
    withRedeemer (ConwayProposing (AsIx 0)) (PLC.I 1)
        . withRedeemer (ConwayProposing (AsIx 1)) (PLC.I 4)
        . mkTx
        . TxBuilder
        $ forM_ [1, 4]
        $ \n ->
            propose (stubTreasuryWithdrawalProposal n) NoProposalScript

-- | A policy minting two assets, with one redeemer.
mintTx :: ConwayTx
mintTx =
    mkTx . TxBuilder $
        mint
            (PolicyID (scriptHashOf 5))
            ( Map.fromList
                [ (AssetName "alpha", 10)
                , (AssetName "beta", 20)
                ]
            )
            (Raw (PLC.I 5))

drepScript :: Int
drepScript = 6

-- | A voter casting two votes, with one redeemer.
voteTx :: ConwayTx
voteTx =
    withRedeemer
        (ConwayVoting (AsIx 0))
        (PLC.I (fromIntegral drepScript))
        . mkTx
        . TxBuilder
        $ do
            vote voter (govActionIdOf 1 0) VoteYes SNothing
            vote voter (govActionIdOf 1 1) VoteYes SNothing
  where
    voter = DRepVoter (ScriptHashObj (scriptHashOf drepScript))

----------------------------------------------------------------------
-- The specification
----------------------------------------------------------------------

spec :: Spec
spec = describe "redeemer-link-type" $ do
    describe "redeemer-linked" $ do
        it "a spend redeemer links the input of its index in the ledger's order, not the order written" $ do
            let inputs = Set.toAscList (spendTx ^. bodyTxL . inputsTxBodyL)
                written = [scriptInput tag ix | (tag, ix) <- spends]
            -- the ledger sorts the inputs, so the order written is not its order
            inputs `shouldSatisfy` (/= written)
            triples <-
                emittedWith
                    []
                    (resolving [(i, scriptHashOf 9) | i <- written])
                    spendTx
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            tx <- transactionNode index
            let usedByInputs =
                    [ ref
                    | input <- listed index tx "hasInput"
                    , ref <- objectsOf index input (cardano "fromTxOutRef")
                    ]
                ledger = redeemersOf spendTx
            length ledger `shouldBe` 3
            -- some redeemer has an index other than the position of its input as written
            [ ()
                | (ConwaySpending (AsIx ix), PLC.I tag) <- ledger
                , Just pos <- [lookup (fromIntegral tag) (zip (map fst spends) [0 :: Integer ..])]
                , pos /= fromIntegral ix
                ]
                `shouldSatisfy` (not . null)
            forM_ ledger $ \case
                (ConwaySpending (AsIx ix), PLC.I tag) -> do
                    node <- redeemerAt nodes "Spend" (fromIntegral ix)
                    target <- linkOf node
                    let expectedIx = fromJust (lookup (fromIntegral tag) spends)
                    outRefOf index target
                        `shouldBe` Right (shortHex (fromIntegral tag), expectedIx)
                    -- the same node the input list of the transaction uses
                    usedByInputs `shouldSatisfy` (target `elem`)
                other -> expectationFailure ("a redeemer that is not a spend: " <> show other)
            -- one redeemer per input, each linking a different node
            Set.size (Set.fromList [t | n <- nodes, t <- rnLinks n]) `shouldBe` 3

        it "a withdrawal redeemer links the withdrawal of its index in the sorted accounts" $ do
            let accounts =
                    Map.keys (unWithdrawals (withdrawTx ^. bodyTxL . withdrawalsTxBodyL))
            accounts `shouldSatisfy` (/= map scriptAccount withdrawals)
            triples <- emittedWith [] Map.empty withdrawTx
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            tx <- transactionNode index
            forM_ (redeemersOf withdrawTx) $ \case
                (ConwayRewarding (AsIx ix), PLC.I n) -> do
                    node <- redeemerAt nodes "Withdraw" (fromIntegral ix)
                    target <- linkOf node
                    -- the ledger says which account the index names
                    accounts !! fromIntegral ix `shouldBe` scriptAccount (fromIntegral n)
                    account <- orFail (objectOf index target (cardano "withdrawalAccount"))
                    orFail (identifierOf index account)
                        >>= (`shouldBe` ("StakeScript", Text.pack (hexOfScript (fromIntegral n))))
                    listed index tx "hasWithdrawal" `shouldSatisfy` (target `elem`)
                other -> expectationFailure ("not a withdrawal redeemer: " <> show other)
            length nodes `shouldBe` 3

        it "a certificate redeemer links the certificate of its position" $ do
            triples <- emittedWith [] Map.empty certTx
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            tx <- transactionNode index
            forM_ (redeemersOf certTx) $ \case
                (ConwayCertifying (AsIx ix), PLC.I n) -> do
                    node <- redeemerAt nodes "Cert" (fromIntegral ix)
                    target <- linkOf node
                    listed index tx "hasCertificate" `shouldSatisfy` (target `elem`)
                    -- position ix of the certificates, and the one of the script the data names
                    (certified !! fromIntegral ix) `shouldBe` fromIntegral n
                    blankLabel target
                        `shouldSatisfy` Text.isSuffixOf ("_cert" <> Text.pack (show (ix + 1)))
                other -> expectationFailure ("not a certificate redeemer: " <> show other)
            length nodes `shouldBe` 3

        it "a proposal redeemer links the proposal of its position" $ do
            triples <- emittedWith [] Map.empty proposalTx
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            tx <- transactionNode index
            length nodes `shouldBe` 2
            forM_ (redeemersOf proposalTx) $ \case
                (ConwayProposing (AsIx ix), _) -> do
                    node <- redeemerAt nodes "Propose" (fromIntegral ix)
                    target <- linkOf node
                    listed index tx "hasProposal" `shouldSatisfy` (target `elem`)
                    blankLabel target
                        `shouldSatisfy` Text.isSuffixOf ("_proposal" <> Text.pack (show (ix + 1)))
                other -> expectationFailure ("not a proposal redeemer: " <> show other)

        it "a mint redeemer of a policy minting two assets links the policy's identifier node, once" $ do
            triples <- emittedWith [] Map.empty mintTx
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            tx <- transactionNode index
            -- two mint entries, one redeemer
            length (listed index tx "hasMint") `shouldBe` 2
            [node] <- pure nodes
            target <- linkOf node
            orFail (identifierOf index target)
                >>= (`shouldBe` ("Policy", Text.pack (hexOfScript 5)))

        it "a vote redeemer of a voter casting two votes links the voter's identifier node, once" $ do
            triples <- emittedWith [] Map.empty voteTx
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            [node] <- pure nodes
            target <- linkOf node
            orFail (identifierOf index target)
                >>= (`shouldBe` ("DRepScript", Text.pack (hexOfScript drepScript)))
            -- the identifier both voter blocks of the votes name
            let voterBlocks =
                    [ s
                    | (s, ps) <- Map.toList index
                    , (p, o) <- ps
                    , p == rdfType
                    , o == cardano "VoterDRep"
                    ]
            length voterBlocks `shouldBe` 2
            [objectsOf index v (cardano "hasIdentifier") | v <- voterBlocks]
                `shouldBe` [[target], [target]]

        it "the policy node of the mint redeemer is the one the overlay entity names" $ do
            let policyHex = hexOfScript 5
                entity =
                    EntityDecl
                        { entityName = "minter"
                        , entitySlug = "minter"
                        , entityIdentifiers =
                            [ EntityIdentifier
                                { entityIdLeafType = Policy
                                , entityIdBytesHex = Text.pack policyHex
                                }
                            ]
                        , entityBech32 = Nothing
                        , entityRole = Nothing
                        , entityPaidVia = Nothing
                        , entitySourceFile = "<in-memory>"
                        , entityLiterals = []
                        }
            triples <- emittedWithEntities [entity] [] Map.empty mintTx
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            [node] <- pure [n | n <- nodes, rnPurpose n == "Mint"]
            target <- linkOf node
            -- the node an overlay entity of the policy reaches through
            -- cardano:hasIdentifier (see the entity block of the golden of 04)
            target
                `shouldBe` Iri (Text.pack ("urn:cardano:id:Policy:" <> policyHex))

        it "the policy node of the mint redeemer in the golden of fixture 04 is the policy of the asset it mints" $ do
            let golden = "test/fixtures/tx-graph/04-mint-spend-script-overlap/expected.ttl"
            triples <- readGoldenTriples golden
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            [node] <- pure [n | n <- nodes, rnPurpose n == "Mint"]
            target <- linkOf node
            objectsOf index target rdfType `shouldBe` [cardano "Identifier"]
            literalsOf index target "leafType" `shouldBe` ["Policy"]
            -- the policy is the first 28 bytes of the asset class the Mint node mints
            let mintedPolicies =
                    [ Text.take 56 hex
                    | (mintNode, ps) <- Map.toList index
                    , cardano "Mint" `elem` objectsOf index mintNode rdfType
                    , (p, asset) <- ps
                    , p == cardano "mintsAsset"
                    , identifier <- objectsOf index asset (cardano "hasIdentifier")
                    , hex <- literalsOf index identifier "bytesHex"
                    ]
            mintedPolicies `shouldSatisfy` (not . null)
            literalsOf index target "bytesHex" `shouldSatisfy` all (`elem` mintedPolicies)
            literalsOf index target "bytesHex" `shouldSatisfy` (not . null)
            -- the control: the identifier of another policy of the golden, the one
            -- the overlay entity declares, is not the policy the transaction mints
            let overlayPolicies =
                    [ Iri iri
                    | (_, ps) <- Map.toList index
                    , (p, Iri iri) <- ps
                    , p == cardano "hasIdentifier"
                    , "urn:cardano:id:Policy:" `Text.isPrefixOf` iri
                    , Iri iri /= target
                    ]
            overlayPolicies `shouldSatisfy` (not . null)
            forM_ overlayPolicies $ \other ->
                literalsOf index other "bytesHex" `shouldSatisfy` all (`notElem` mintedPolicies)

        it "a redeemer of an index the transaction has no item for gets no edge, whatever its purpose" $ do
            forM_
                [ ConwaySpending (AsIx 7)
                , ConwayMinting (AsIx 7)
                , ConwayRewarding (AsIx 7)
                , ConwayCertifying (AsIx 7)
                , ConwayVoting (AsIx 7)
                , ConwayProposing (AsIx 7)
                ]
                $ \purpose -> do
                    let tx = withRedeemer purpose (PLC.I 1) spendTx
                    triples <- emittedWith [] Map.empty tx
                    nodes <- orFail (redeemerNodes (indexOf triples))
                    [n | n <- nodes, rnIndex n == 7] `shouldSatisfy` ((== 1) . length)
                    [n | n <- nodes, rnIndex n == 7, not (null (rnLinks n))] `shouldBe` []

    describe "redeemer-typed-by-package" $ do
        let typedAmount index node =
                [ literalLexical l
                | (p, Lit l) <- Map.findWithDefault [] node index
                , localOf p == "Go_amount"
                ]
            errorsOf index node =
                [() | (p, _) <- Map.findWithDefault [] node index, p == cardano "decodeError"]
            rawOf index node =
                [() | (p, _) <- Map.findWithDefault [] node index, p == cardano "hasRawBytes"]
            localOf = \case
                Iri iri -> Text.takeWhileEnd (\c -> c /= '#' && c /= '/' && c /= ':') iri
                _ -> ""
            -- the one redeemer of the transaction, with its data node, under the blueprints
            typedBy blueprints utxo tx = do
                triples <- emittedWith blueprints utxo tx
                let index = indexOf triples
                nodes <- orFail (redeemerNodes index)
                [node] <- pure nodes
                pure (index, rnData node)
            single = mkTx . TxBuilder
            go = Raw (PLC.Constr 0 [PLC.I 42])
            noGo = Raw (PLC.Constr 1 [PLC.I 42])
            spendOne r = single $ spendScript (scriptInput 1 0) r >> void (output (scriptOutputOf (scriptHashOf 9)))
            spendUtxoOne = resolving [(scriptInput 1 0, scriptHashOf 8)]
            withdrawOne r = single $ withdrawScript (scriptAccount 8) (Coin 1) r
            certOne r = single $ void (certify (scriptDelegation 8) (ScriptCert r))
            mintOne r = single $ mint (PolicyID (scriptHashOf 8)) (Map.singleton (AssetName "a") 1) r
            -- the last column: the purpose resolved no script before this
            -- change, so its data node already carried the raw bytes, and a
            -- typing keeps them; a spend or mint redeemer typed today loses them
            purposes =
                [ ("spend", spendOne, spendUtxoOne, False)
                , ("mint", mintOne, Map.empty, False)
                , ("withdrawal", withdrawOne, Map.empty, True)
                , ("certificate", certOne, Map.empty, True)
                ]
        forM_ purposes $ \(name, build, utxo, keepsRawBytes) -> do
            it ("a " <> name <> " redeemer of a script the blueprints name is typed by the redeemer schema") $ do
                (index, dataNode) <- typedBy (blueprintFor (scriptHashOf 8)) utxo (build go)
                typedAmount index dataNode `shouldBe` ["42"]
                errorsOf index dataNode `shouldBe` []
                length (rawOf index dataNode) `shouldBe` (if keepsRawBytes then 1 else 0)
            it ("a " <> name <> " redeemer the blueprint does not decode keeps the failure record") $ do
                (index, dataNode) <- typedBy (blueprintFor (scriptHashOf 8)) utxo (build noGo)
                typedAmount index dataNode `shouldBe` []
                length (errorsOf index dataNode) `shouldBe` 1
                length (rawOf index dataNode) `shouldBe` 1
            it ("a " <> name <> " redeemer of a script no blueprint names has its raw bytes only") $ do
                (index, dataNode) <- typedBy (blueprintFor (scriptHashOf 77)) utxo (build go)
                typedAmount index dataNode `shouldBe` []
                errorsOf index dataNode `shouldBe` []
                length (rawOf index dataNode) `shouldBe` 1

    describe "redeemer-structure" $ do
        let nested =
                PLC.Constr
                    0
                    [ PLC.I (-7)
                    , PLC.B "ab"
                    , PLC.List [PLC.I 1, PLC.Constr 3 []]
                    , PLC.Map [(PLC.I 2, PLC.B "cd"), (PLC.I 2, PLC.I 3)]
                    ]
            treeOfRedeemer index node = do
                root <- objectOf index (rnData node) (cardano "hasPlutusData")
                readTree index root
        it "every redeemer data node reads back as its data, with no blueprint" $ do
            let tx =
                    mkTx . TxBuilder $ do
                        void (spendScript (scriptInput 1 0) (Raw nested))
                        void (spendScript (scriptInput 2 0) (Raw (PLC.I 5)))
                        void (output (scriptOutputOf (scriptHashOf 9)))
            triples <- emittedWith [] (resolving [(scriptInput 1 0, scriptHashOf 8), (scriptInput 2 0, scriptHashOf 8)]) tx
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            length nodes `shouldBe` 2
            trees <- mapM (orFail . treeOfRedeemer index) nodes
            sortOn show trees `shouldBe` sortOn show [treeOf nested, treeOf (PLC.I 5)]
        it "and when a blueprint types it, beside the typed fields" $ do
            let tx =
                    mkTx . TxBuilder $ do
                        void (spendScript (scriptInput 1 0) (Raw (PLC.Constr 0 [PLC.I 42])))
                        void (output (scriptOutputOf (scriptHashOf 9)))
            triples <-
                emittedWith
                    (blueprintFor (scriptHashOf 8))
                    (resolving [(scriptInput 1 0, scriptHashOf 8)])
                    tx
            let index = indexOf triples
            [node] <- orFail (redeemerNodes index)
            tree <- orFail (treeOfRedeemer index node)
            tree `shouldBe` treeOf (PLC.Constr 0 [PLC.I 42])
        it "the redeemer of every purpose has it" $ do
            forM_ [spendTx, withdrawTx, certTx, mintTx, voteTx, proposalTx] $ \tx -> do
                triples <- emittedWith [] (resolving [(i, scriptHashOf 9) | (tag, ix) <- spends, let i = scriptInput tag ix]) tx
                let index = indexOf triples
                nodes <- orFail (redeemerNodes index)
                nodes `shouldSatisfy` (not . null)
                forM_ nodes $ \node ->
                    objectsOf index (rnData node) (cardano "hasPlutusData")
                        `shouldSatisfy` ((== 1) . length)

    describe "nothing-removed" $ do
        it "a redeemer node keeps its purpose, index, data hash, raw bytes and execution units" $ do
            triples <- emittedWith [] Map.empty withdrawTx
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            length nodes `shouldBe` 3
            forM_ nodes $ \node -> do
                objectsOf index (rnNode node) (cardano "hasExUnits") `shouldSatisfy` ((== 1) . length)
                objectsOf index (rnData node) rdfType `shouldSatisfy` (cardano "Datum" `elem`)
                objectsOf index (rnData node) (cardano "hasHash") `shouldSatisfy` ((== 1) . length)
                objectsOf index (rnData node) (cardano "hasRawBytes") `shouldSatisfy` ((== 1) . length)
        forM_ goldens $ \slug ->
            it ("the golden of " <> slug <> " holds every triple it held before, and more") $ do
                before <- readGoldenTriples ("test/fixtures/redeemer-link/baseline/" <> slug <> ".ttl")
                now <- readGoldenTriples ("test/fixtures/tx-graph/" <> slug <> "/expected.ttl")
                let missing = Set.toList (Set.fromList before `Set.difference` Set.fromList now)
                missing `shouldBe` []
                -- the redeemers of the golden are linked: the golden grew
                [() | Triple _ p _ <- now, p == cardano "redeemerFor"]
                    `shouldSatisfy` (not . null)

    describe "vocabulary-declared" $ do
        it "every cardano: term on a redeemer node is declared with a label and a comment" $ do
            triples <- emittedWith [] Map.empty withdrawTx
            vocabulary <- TextEncoding.decodeUtf8 <$> BS.readFile "vocab/cardano/transactions.ttl"
            let index = indexOf triples
            nodes <- orFail (redeemerNodes index)
            let declared = declaredIn (vocabularyTriples vocabulary)
                used =
                    Set.fromList
                        ( [ t
                          | n <- nodes
                          , (p, o) <- Map.findWithDefault [] (rnNode n) index
                          , t <- p : [o | p == rdfType]
                          ]
                        )
                locals =
                    [ Text.drop (Text.length cardanoPrefix) iri
                    | Iri iri <- Set.toList used
                    , cardanoPrefix `Text.isPrefixOf` iri
                    ]
            locals `shouldSatisfy` ("redeemerFor" `elem`)
            -- hasIndex predates this change and its domain is a blank-node
            -- union the statement reader of the structure spec refuses; it is
            -- declared with a label and a comment at its own line.
            forM_ (filter (`notElem` ["hasIndex"]) locals) $ \local ->
                (local, declared local) `shouldBe` (local, True)
            -- the same vocabulary with the comment of the new term made into something else
            let marker = "rdfs:comment"
                (before, after) = Text.breakOn "cardano:redeemerFor" vocabulary
                (head', rest) = Text.breakOn marker after
                mutated = before <> head' <> "rdfs:seeAlso" <> Text.drop (Text.length marker) rest
            unless (Text.null after) $
                mutated `shouldSatisfy` (/= vocabulary)
            declaredIn (vocabularyTriples mutated) "redeemerFor" `shouldBe` False
  where
    cardanoPrefix = "https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#"
    goldens =
        [ "04-mint-spend-script-overlap"
        , "15-amaru-disburse-network-compliance"
        , "17-amaru-disburse-contingency"
        ]

-- | The triples of a Turtle file.
readGoldenTriples :: FilePath -> IO [Triple]
readGoldenTriples path = do
    bytes <- BS.readFile path
    either (fail . Text.unpack . renderRefusal) (pure . graphTriples) $
        readTurtleGraph defaultLimits path bytes
