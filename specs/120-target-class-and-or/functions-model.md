# Functions — 120

No new public function. One public type changes: the record `Shape`
(`Cardano.Tx.Shacl.Shapes`) gains the field `shapeClasses`, so code that builds or
matches `Shape` positionally must add it; tx-rdf-rules' CHANGELOG names it as a
breaking change. Other public signatures of `tx-rdf-rules` stay as they are.
