# Recorded graphs

One folder for each vocabulary version the emitter supports, and in it one
folder for each case: the transaction, its resolved inputs, the datums of its
producers and the blueprints, as bytes, and `graph.nt`, the graph they give.
Each version's folder also holds `recorded-for`, the ontology IRI and version
name it was recorded for, which the recorder writes when it starts the folder.
The test compares what each version writes now with what is recorded here. See
[What a version promises](../../../docs/vocab.md#what-a-version-promises-about-the-graph).

To record the cases a version does not have yet, from the root of the
repository:

```sh
VOCABULARY_GRAPHS_RECORD=1 cabal test unit-tests -O0 \
  --test-options='--match "vocabulary versions"'
```

The recorder writes only what is missing, and nothing in a folder that does not
state the version. A recording is not
rewritten: a graph that changes belongs to a new version.
