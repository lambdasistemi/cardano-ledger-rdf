# Plan — 131

OWNER slice `view-reader-escapes`. RED: TurtleSpec cases for the issue's
reproduction, every ECHAR, the round trip with the emitter and the refusals,
plus an asset-flow case on an emitted graph with a mismatched datum; failing at
main. GREEN: the string reader of `Cardano.Tx.View.Turtle` finds the closing
quote past escapes and unescapes the literal.
