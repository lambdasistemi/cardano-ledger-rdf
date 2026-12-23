{- |
Module      : Cardano.Tx.RuleSetBlueprintSpec
Description : A package's blueprint is read whole or refused.
License     : Apache-2.0

A package is loaded with a blueprint written into it. A schema keyword
the loader does not read, and a reference in effect to no definition, are
refused wherever a schema can stand; what the format page allows loads.
The other readers of a blueprint keep reading what they read.
-}
module Cardano.Tx.RuleSetBlueprintSpec (spec) where

import Control.Monad (forM_, void, (>=>))
import Data.Aeson (Value (..), object, (.=))
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Either (isRight)
import Data.Text (Text)
import Data.Text qualified as Text
import System.FilePath ((</>))
import Test.Hspec (
    Spec,
    describe,
    expectationFailure,
    it,
    shouldBe,
    shouldNotBe,
    shouldSatisfy,
 )

import Cardano.Tx.Blueprint (parseBlueprintJSON)
import Cardano.Tx.RuleSet (
    PackageRefusal (..),
    RefusalFile (..),
    RefusalReason (..),
    loadRuleSetPackage,
    renderPackageRefusal,
 )

import Fixtures.RuleSet.Support (shouldLoad, withPackageCopy)

spec :: Spec
spec = do
    describe "unread-keyword-refused" unreadSpec
    describe "dangling-reference-refused" danglingSpec
    describe "allowed-blueprints-still-load" allowedSpec
    describe "a refused name is printed by the page's rule" printedSpec

-- * Where a schema can stand

{- | A blueprint that holds a schema at one place. Every place a reader
of the format can meet a schema has one, the unused ones included.
-}
places :: [(String, Value -> Value)]
places =
    [ ("the datum", \s -> blueprint [] [validator "datum" s])
    , ("the redeemer", \s -> blueprint [] [validator "redeemer" s])
    ,
        ( "the datum of a later validator"
        , \s -> blueprint [] [validator "datum" empty, validator "datum" s]
        )
    ,
        ( "the redeemer of a later validator"
        , \s ->
            blueprint
                []
                [validator "redeemer" empty, validator "redeemer" s]
        )
    , ("a definition nothing refers to", \s -> blueprint [("Spare", s)] [])
    ,
        ( "a definition in use"
        , \s ->
            blueprint
                [("Used", s)]
                [validator "datum" (ref "Used")]
        )
    , ("a wrapped schema", at $ \s -> object ["schema" .= s])
    , ("an alternative", at $ \s -> object ["anyOf" .= [empty, s]])
    , ("a field", at $ \s -> constructor [empty, s])
    , ("the items of a list", at $ \s -> list s)
    , ("one of the items of a list", at $ \s -> list [empty, s])
    , ("the keys of a map", at $ \s -> dictionary s empty)
    , ("the values of a map", at $ \s -> dictionary empty s)
    ,
        ( "a schema four levels down"
        , at $ \s ->
            constructor [list (dictionary empty (object ["anyOf" .= [s]]))]
        )
    ]
  where
    at wrap s = blueprint [] [validator "datum" (wrap s)]

empty :: Value
empty = object []

ref :: Text -> Value
ref name = object ["$ref" .= ("#/definitions/" <> name)]

constructor :: [Value] -> Value
constructor fields =
    object
        [ "dataType" .= ("constructor" :: Text)
        , "index" .= (0 :: Int)
        , "fields" .= fields
        ]

list :: (Aeson.ToJSON items) => items -> Value
list items =
    object ["dataType" .= ("list" :: Text), "items" .= items]

dictionary :: Value -> Value -> Value
dictionary keys values =
    object
        ["dataType" .= ("map" :: Text), "keys" .= keys, "values" .= values]

validator :: Text -> Value -> Value
validator argument schema =
    object [Key.fromText argument .= object ["schema" .= schema]]

blueprint :: [(Text, Value)] -> [Value] -> Value
blueprint definitions validators =
    object
        [ "preamble"
            .= object
                [ "title" .= ("t" :: Text)
                , "plutusVersion" .= ("v3" :: Text)
                ]
        , "definitions"
            .= object [Key.fromText k .= v | (k, v) <- definitions]
        , "validators" .= validators
        ]

-- * Loading a package with a blueprint

blueprintFile :: FilePath
blueprintFile = "blueprints/annotations.cip57.json"

loadWith ::
    Value -> (Either PackageRefusal () -> IO a) -> IO a
loadWith value answer =
    withPackageCopy "blueprint-annotations" $ \root -> do
        Aeson.encodeFile (root </> blueprintFile) value
        loadRuleSetPackage Nothing root >>= answer . void

{- | Whether the words of a refusal identify a name: it stands in them
between double quotes. A name found anywhere would count @not@ in "not a
CIP-57 blueprint" and the empty name everywhere.
-}
identifies :: Text -> Text -> Bool
identifies name = Text.isInfixOf ("\"" <> name <> "\"")

-- | The blueprint is refused as invalid content, in words naming this.
refusedNaming :: Text -> Value -> IO ()
refusedNaming name value =
    loadWith value $ \case
        Left (PackageRefusal (AtFile file) (InvalidContent words'))
            | file == blueprintFile
            , identifies name words' ->
                pure ()
        Left refusal ->
            expectationFailure (Text.unpack (renderPackageRefusal refusal))
        Right () -> expectationFailure ("loaded " <> show (Aeson.encode value))

loads :: Value -> IO ()
loads value =
    loadWith value $ \case
        Left refusal ->
            expectationFailure (Text.unpack (renderPackageRefusal refusal))
        Right () -> pure ()

-- * Unread keywords

unreadSpec :: Spec
unreadSpec = do
    it "does not count a refusal that names no keyword as naming one" $
        forM_ ["not", "", "oneOf", "#/definitions/Absent"] $ \name ->
            identifies name "not a CIP-57 blueprint: unknown keyword"
                `shouldBe` False

    forM_ places $ \(place, hold) ->
        it ("is refused in " <> place) $
            refusedNaming "oneOf" (hold (object ["oneOf" .= [empty]]))

    let datum s = blueprint [("Used", empty)] [validator "datum" s]
    forM_
        [ ("schema", "schema" .= empty)
        , ("$ref", "$ref" .= ("#/definitions/Used" :: Text))
        , ("anyOf", "anyOf" .= [empty])
        , ("dataType", "dataType" .= ("integer" :: Text))
        ]
        $ \(beside, member) ->
            it ("is refused beside " <> beside) $
                refusedNaming "minimum" $
                    datum (object [member, "minimum" .= (0 :: Int)])

    forM_
        [ ("null", Null)
        , ("a boolean", Bool False)
        , ("a number", Number 1)
        , ("a string", String "x")
        , ("an array", Aeson.toJSON ([] :: [Value]))
        , ("an object", empty)
        ]
        $ \(what, value) ->
            it ("is refused when its value is " <> what) $
                refusedNaming "const" (datum (object ["const" .= value]))

    forM_ ["allOf", "not", "enum", "maxLength", "OneOf", "Title", ""] $
        \keyword ->
            it ("is refused for the name " <> show keyword) $
                refusedNaming keyword $
                    datum (object [Key.fromText keyword .= True])

    it "is left to the other readers of a blueprint" $
        parseBlueprintJSON
            (Aeson.encode (datum (object ["oneOf" .= [empty]])))
            `shouldSatisfy` isRight

-- * References to no definition

danglingSpec :: Spec
danglingSpec = do
    forM_ places $ \(place, hold) ->
        it ("is refused in " <> place) $
            refusedNaming "#/definitions/Absent" (hold (ref "Absent"))

    it "is refused when a title stands beside it" $
        refusedNaming "#/definitions/Absent" $
            blueprint
                []
                [ validator "datum" $
                    object
                        [ "title" .= ("t" :: Text)
                        , "$ref" .= ("#/definitions/Absent" :: Text)
                        ]
                ]

    it "is named as it is written" $
        refusedNaming "#/definitions/a~1b~0c" $
            blueprint [] [validator "datum" (ref "a~1b~0c")]

    it "is left to the other readers of a blueprint" $
        parseBlueprintJSON
            (Aeson.encode (blueprint [] [validator "datum" (ref "Absent")]))
            `shouldSatisfy` isRight

-- * How a refused name is printed

-- | The printed refusal of a blueprint.
printed :: Value -> IO Text
printed value =
    loadWith value $ \case
        Left refusal -> pure (renderPackageRefusal refusal)
        Right () -> fail ("loaded " <> show (Aeson.encode value))

printedSpec :: Spec
printedSpec = do
    let keyword name =
            blueprint
                []
                [ validator "datum" $
                    object [Key.fromText name .= True]
                ]
        missing name = blueprint [] [validator "datum" (ref name)]
    forM_
        [ ("keyword", keyword, "")
        , ("missing definition", missing, "#/definitions/")
        ]
        $ \(what, holding, stem) -> do
            let prints name written =
                    printed (holding name)
                        >>= (`shouldSatisfy` identifies (stem <> written))
            it ("escapes a double quote in a " <> what) $
                prints "a\"b" "a\\\"b"
            it ("escapes a backslash in a " <> what) $
                prints "a\\b" "a\\\\b"
            it ("escapes a newline in a " <> what) $
                prints "a\nb" "a\\x{a}b"
            it ("prints two different names of a " <> what <> " apart") $ do
                newline <- printed (holding "a\nb")
                written <- printed (holding "a\\x{a}b")
                newline `shouldNotBe` written

-- * What still loads

allowedSpec :: Spec
allowedSpec = do
    it "loads the committed package with annotations and recursion" $
        withPackageCopy
            "blueprint-annotations"
            (loadRuleSetPackage Nothing >=> shouldLoad)

    let datum s = blueprint [("Used", empty)] [validator "datum" s]
    forM_ places $ \(place, hold) ->
        it ("loads annotations and an untyped schema in " <> place) $
            loads . hold $
                object
                    [ "title" .= ("t" :: Text)
                    , "description" .= ("d" :: Text)
                    , "$comment" .= ("c" :: Text)
                    ]

    forM_
        [ "title"
        , "schema"
        , "$ref"
        , "anyOf"
        , "dataType"
        , "index"
        , "fields"
        , "items"
        , "keys"
        , "values"
        , "description"
        , "$comment"
        ]
        $ \member ->
            it ("loads " <> Text.unpack member <> " written null") $
                loads (datum (object [Key.fromText member .= Null]))

    it "loads definitions that refer to each other" $
        loads $
            blueprint
                [ ("A", constructor [ref "B"])
                , ("B", object ["anyOf" .= [ref "A", ref "B"]])
                ]
                [validator "datum" (ref "A")]

    it "loads a reference to a name written with escapes" $
        loads $
            blueprint
                [("a/b~c", empty)]
                [validator "datum" (ref "a~1b~0c")]

    let unread = object ["oneOf" .= [empty]]
        dangling = ref "Absent"
    forM_
        [
            ( "anyOf and dataType after schema"
            , object
                [ "schema" .= empty
                , "$ref" .= ("#/definitions/Absent" :: Text)
                , "anyOf" .= [unread]
                , "dataType" .= ("nonsense" :: Text)
                ]
            )
        ,
            ( "anyOf after $ref"
            , object
                [ "$ref" .= ("#/definitions/Used" :: Text)
                , "anyOf" .= [unread, dangling]
                ]
            )
        ,
            ( "fields after anyOf"
            , object
                [ "anyOf" .= [empty]
                , "dataType" .= ("constructor" :: Text)
                , "fields" .= [dangling]
                ]
            )
        ,
            ( "items beside an integer"
            , object ["dataType" .= ("integer" :: Text), "items" .= unread]
            )
        ,
            ( "keys and values with no type"
            , object ["keys" .= unread, "values" .= dangling]
            )
        ]
        $ \(what, schema) ->
            it ("does not judge what has no effect: " <> what) $
                loads (datum schema)

    it "loads members outside a schema, whatever they are" $
        loads $
            object
                [ "preamble"
                    .= object
                        [ "title" .= ("t" :: Text)
                        , "plutusVersion" .= ("v3" :: Text)
                        , "oneOf" .= True
                        ]
                , "oneOf" .= True
                , "validators"
                    .= [ object
                            [ "compiledCode" .= ("00" :: Text)
                            , "parameters" .= [unread]
                            , "datum"
                                .= object
                                    ["schema" .= empty, "oneOf" .= [dangling]]
                            ]
                       ]
                ]
