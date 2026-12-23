# The packages before their examples were repaired

`payments` and `register-advance` as they were at commit `9403fd1`, byte for
byte. Their examples spend placeholder inputs that no producer resolves. A test
loads them: each still has the identity it had, and the examples check reports
those examples. Do not edit these files.

The packages of `invalid/` that carry one defect on a copy of `payments` were
made from this copy, so the conformance specification compares them with it.
