{- |
Module      : Cardano.Tx.RuleSet.Overlay
Description : Compiling the overlay of a rule set package.
License     : Apache-2.0

The overlay names what the signer watches, as @cardano:Entity@
declarations with blank @cardano:Identifier@ nodes. It is compiled so
that every identifier node becomes the IRI the transaction graph gives
the same identifier (@urn:cardano:id:\<leaf type\>:\<hex\>@): a rule can
then join the overlay's statements to the graph's. An overlay with
@owl:imports@, or with an identifier that is not in the form of its leaf
type, is refused: it would silently match nothing.
-}
module Cardano.Tx.RuleSet.Overlay (
    compileOverlay,
) where

import Cardano.Tx.Graph.Emit.Vocab (cardanoPrefix)
import Cardano.Tx.Graph.Rules.Load.Parse.Turtle (
    parsePackageOverlay,
    requireSeen,
 )
import Cardano.Tx.Graph.Rules.Load.Types (RulesLoadError (..))
import Cardano.Tx.Quote (quoteText)
import Cardano.Tx.RuleSet.Types (
    PackageOverlay (..),
    PackageRefusal (..),
    RefusalFile (..),
    RefusalReason (..),
 )
import Cardano.Tx.Shacl (
    Literal (..),
    Term (..),
    Triple (..),
    defaultLimits,
    graphTriples,
    renderRefusal,
 )
import Cardano.Tx.Shacl.Rdf (graphFromList, rdfType)
import Cardano.Tx.Shacl.Turtle (parseTurtle)
import Control.Monad (forM, unless)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.Char (generalCategory, isControl)
import Data.Char qualified as Char
import Data.List (sort)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Text.Encoding qualified as TextEncoding

-- | Compiles the overlay file at a package-relative path.
compileOverlay ::
    FilePath -> ByteString -> Either PackageRefusal PackageOverlay
compileOverlay file bytes = do
    checked <-
        first (refuse . InvalidContent . loadError) $
            parsePackageOverlay file bytes
    written <-
        first (refuse . InvalidContent . renderRefusal) $
            parseTurtle defaultLimits file bytes
    first (refuse . InvalidContent) (requireSeen checked written)
    let statements = graphTriples (graphFromList (map fst written))
        -- judged on the statements that join the transaction graph
        imports =
            [ target
            | Triple _ p target <- statements
            , p == Iri "http://www.w3.org/2002/07/owl#imports"
            ]
    unless (null imports) . Left . refuse . InvalidContent $
        "owl:imports is not followed: "
            <> Text.intercalate
                ", "
                [quoteText target | Iri target <- imports]
    identifiers <- first (refuse . InvalidContent) (identifierNodes statements)
    let rename = \case
            Blank label ->
                Map.findWithDefault
                    (Blank ("overlay:" <> label))
                    (Blank label)
                    identifiers
            term -> term
        renamed =
            [Triple (rename s) p (rename o) | Triple s p o <- statements]
    pure
        PackageOverlay
            { overlayFile = file
            , overlayTriples = renamed
            , overlayEntities = entityDeclarations renamed
            }
  where
    refuse = PackageRefusal (AtFile file)
    loadError = \case
        ParserError _ line why ->
            "line " <> Text.pack (show line) <> ": " <> why
        other -> Text.pack (show other)

{- | The IRI each identifier node becomes. A value that is not the
canonical lowercase hex of its leaf type would match nothing, so it is
refused.
-}
identifierNodes :: [Triple] -> Either Text (Map Term Term)
identifierNodes statements =
    fmap Map.fromList . forM nodes $ \node -> do
        leaf <- literal node "leafType"
        hex <- literal node "bytesHex"
        unless (validBytes leaf hex) . Left $
            "the "
                <> leaf
                <> " bytes \""
                <> visible hex
                <> "\" are not the lowercase hex of that identifier"
        pure (node, Iri ("urn:cardano:id:" <> leaf <> ":" <> hex))
  where
    nodes =
        [ s
        | Triple s p o <- statements
        , p == rdfType
        , o == Iri (cardano "Identifier")
        ]
    literal node name =
        case [ literalLexical found
             | Triple s p (Lit found) <- statements
             , s == node
             , p == Iri (cardano name)
             ] of
            [value] -> Right value
            _ ->
                Left
                    ( "an identifier does not have exactly one cardano:"
                        <> name
                    )
    validBytes leaf hex
        | leaf == "GovActionId" = govActionToken hex
        | leaf == "AssetClass" =
            even (Text.length hex)
                && Text.length hex >= 56
                && Text.length hex <= 120
                && Text.all lowerHexDigit hex
        | leaf `elem` credentialLeaves = lowerHex 56 hex
        | otherwise = lowerHex 64 hex
    credentialLeaves =
        [ "PaymentKey"
        , "PaymentScript"
        , "StakeKey"
        , "StakeScript"
        , "ScriptHash"
        , "Policy"
        , "PoolId"
        , "DRepKey"
        , "DRepScript"
        , "CommitteeColdKey"
        , "CommitteeColdScript"
        , "CommitteeHotKey"
        , "CommitteeHotScript"
        ]

{- | The token the graph gives a governance action: the transaction id in
lowercase hex, a colon, and the index in decimal.
-}
govActionToken :: Text -> Bool
govActionToken token = case Text.splitOn ":" token of
    [txid, index] -> lowerHex 64 txid && decimalIndex index
    _ -> False
  where
    decimalIndex index =
        not (Text.null index)
            && Text.all (`elem` ['0' .. '9']) index
            && (index == "0" || Text.head index /= '0')
            && Text.length index <= 5
            && Text.foldl' (\n c -> n * 10 + fromEnum c - 48) 0 index <= 65535

lowerHex :: Int -> Text -> Bool
lowerHex size text = Text.length text == size && Text.all lowerHexDigit text

lowerHexDigit :: Char -> Bool
lowerHexDigit c = c `elem` ("0123456789abcdef" :: String)

cardano :: Text -> Text
cardano = (cardanoPrefix <>)

{- | The entities of the overlay, written the way the asset-flow view
reads them. The identifiers of an entity are listed in the order of
their IRIs, so the text does not depend on how an identifier node was
spelled (a blank node label or its IRI).
-}
entityDeclarations :: [Triple] -> ByteString
entityDeclarations statements =
    TextEncoding.encodeUtf8 . Text.unlines $
        [ "<urn:overlay:entity:"
            <> Text.pack (show n)
            <> "> a cardano:Entity ; rdfs:label \""
            <> plain label
            <> "\" ; cardano:hasIdentifier <"
            <> identifier
            <> "> ."
        | (n, (entity, label)) <- zip [1 :: Int ..] labelled
        , Iri identifier <- sort (objects entity (cardano "hasIdentifier"))
        ]
  where
    labelled =
        [ (s, literalLexical label)
        | Triple s p o <- statements
        , p == rdfType
        , o == Iri (cardano "Entity")
        , Lit label <- objects s rdfsLabel
        ]
    objects s p =
        [o | Triple s' p' o <- statements, s' == s, p' == Iri p]
    plain = Text.filter (\c -> c /= '"' && c /= '\\') . visible
    rdfsLabel = "http://www.w3.org/2000/01/rdf-schema#label"

-- | A line safe to show on a terminal.
visible :: Text -> Text
visible = Text.map $ \c ->
    if c /= '\t' && (isControl c || generalCategory c == Char.Format)
        then ' '
        else c
