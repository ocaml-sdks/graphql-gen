(** The schema's types, with no values: the phantom types of its objects, interfaces and unions, its connections, enums, custom scalars and input objects. The modules of the types refer to each other through these, without recursive modules. *)

type query = Graphql_select.query
type mutation = Graphql_select.mutation

(** The type of the identifiers that the schema does not tie to a type. *)
type any

(* Objects, interfaces and unions. *)

type shape
type thing
type search_result

(* Enums. *)

type kind = [ `Small | `LARGE | `Unknown_2 | `Date_ASC | `OLD | `Unknown of string ]
type locale = [ `EN | `FR | `Unknown of string ]
