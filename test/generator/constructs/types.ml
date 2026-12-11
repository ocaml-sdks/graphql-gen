(** The schema's types, with no values: the phantom types of its objects, interfaces and unions, its connections, enums, custom scalars and input objects. The modules of the types refer to each other through these, without recursive modules. *)

type query = Graphql_select.query
type mutation = Graphql_select.mutation

(** The type of the identifiers that the schema does not tie to a type. *)
type any

(* Objects, interfaces and unions. *)

type shape
type thing
type page_info
type list_2
type search_result

(* Connections. *)

type thing_connection = (thing, [ `ThingConnection ]) Graphql_select.connection

(* Orders. *)

type thing_order = [ `ThingOrder ] Graphql_select.Order.t

(* Enums. *)

type kind = [ `Small | `LARGE | `Unknown_2 | `Date_ASC | `OLD | `Unknown of string ]
type locale = [ `EN | `FR | `Unknown of string ]

(* Custom scalars. *)

type url = Url of string [@@unboxed]

(* Input objects. *)

type thing_filter = [ `ThingFilter ] Graphql_select.Input.t
type rename_input = [ `RenameInput ] Graphql_select.Input.t
type event_filter = [ `EventFilter ] Graphql_select.Input.t
type thing_ref = [ `ThingRef ] Graphql_select.Input.t
