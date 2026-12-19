{- |
Module      : Cardano.Tx.Shacl.Sparql
Description : The SPARQL SELECT subset a shape constraint may use
License     : Apache-2.0

= Grammar

@
query      ::= (\'PREFIX\' PNAME_NS IRIREF)* select
select     ::= \'SELECT\' \'DISTINCT\'? (Var | \'(\' \'SUM\' \'(\' expression \')\' \'AS\' Var \')\')+
               \'WHERE\'? group (\'GROUP\' \'BY\' Var+)?
group      ::= \'{\' (triples \'.\'? | filter \'.\'? | subquery)* \'}\'
subquery   ::= select | \'{\' select \'}\' \'.\'?
triples    ::= term verb term (\',\' term)* (\';\' (verb term (\',\' term)*)?)*
verb       ::= \'a\' | iri | Var
filter     ::= \'FILTER\' \'(\' expression comparison expression \')\'
             | \'FILTER\' \'NOT\' \'EXISTS\' group
expression ::= operand | expression (\'+\' | \'-\' | \'*\') expression | \'(\' expression \')\'
comparison ::= \'=\' | \'!=\' | \'<\' | \'<=\' | \'>\' | \'>=\'
@

Triple patterns not separated by a filter need a @.@ between them. The
query must project @$this@, which is bound to the focus node before the
query is evaluated. A subquery sees only @$this@ and is joined with its group
on the variables it projects; a bare @select@ is the whole of its group. The
expressions are read through the productions of SPARQL 1.1 section 19.8.
A query that totals with @SUM@ groups by the variables it projects, @$this@ among
them. A subquery under @NOT EXISTS@ may project only @$this@ and variables the
query mentions nowhere outside it, and the total of a subquery may not be a
variable of a triple pattern of an enclosing group; both are refused.

= Semantics

Patterns match terms by RDF term identity, so @1@ does not match
@\"01\"^^xsd:integer@. A filter applies to its whole group, and a group
under @NOT EXISTS@ sees the bindings of the groups around it. A filter
that reads an unbound variable, or that SPARQL calls a type error, is
false.

@=@ and @!=@ compare @xsd:integer@ (and its derived types) and
@xsd:boolean@ by value; other terms by identity. Literals of different
kinds (a string and a number) are unequal; literals of an unknown
datatype, or ill-formed ones, that are not the same term are a type
error. @\<@, @\<=@, @>@ and @>=@ compare @xsd:integer@ values.

A comparison that SPARQL engines answer from a value space this subset
does not implement (decimals, floating point, dates and times, the order
of strings or booleans) refuses the validation: answering false could
hide a violation.

Each solution is one result; duplicate solutions are kept unless the query is
@DISTINCT@, which keeps one row for each distinct row of the projected
variables. A grouped query is one row for each group. @+@, @-@ and @*@ are over
integers; an operand that is no number makes the filter false, and one in a
value space this subset does not implement refuses the validation, as does a
@SUM@ over one. A @SUM@ whose expression is a type error in a solution is left
unbound. Each @SELECT@ keeps at most @maxResults@ rows. Prefixes come
from the @sh:prefixes@ declarations and from inline @PREFIX@ lines, which
win; prefixes of the surrounding Turtle document do not apply.
-}
module Cardano.Tx.Shacl.Sparql (
    Var,
    Query (..),
    Total (..),
    Group (..),
    Pattern (..),
    PTerm (..),
    Filter (..),
    Expr (..),
    Arithmetic (..),
    Comparison (..),
    parseQuery,
    solutions,
) where

import Cardano.Tx.Shacl.Sparql.Eval (solutions)
import Cardano.Tx.Shacl.Sparql.Parse (parseQuery)
import Cardano.Tx.Shacl.Sparql.Syntax
