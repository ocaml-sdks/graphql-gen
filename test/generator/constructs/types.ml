(** The schema's types, with no values: the phantom types of its objects, interfaces and unions, its connections, enums, custom scalars and input objects. The modules of the types refer to each other through these, without recursive modules. *)

type query = Graphql_select.query
type mutation = Graphql_select.mutation

(** The type of the identifiers that the schema does not tie to a type. *)
type any

(* Objects, interfaces and unions. *)

type shape
(** @canonical Constructs.Shape.t *)

type thing
(** @canonical Constructs.Thing.t *)

type page_info
(** @canonical Constructs.Page_info.t *)

type list_2
(** @canonical Constructs.List_2.t *)

type search_result
(** @canonical Constructs.Search_result.t *)

(* Connections. *)

type thing_connection = (thing, [ `ThingConnection ]) Graphql_select.connection
(** @canonical Constructs.Thing_connection.t *)

(* Orders. *)

type thing_order = [ `ThingOrder ] Graphql_select.Order.t
(** @canonical Constructs.Thing_order.t *)

(* Enums. *)

type kind = [ `Small | `LARGE | `Unknown_2 | `Date_ASC | `OLD | `Unknown of string ]
(** @canonical Constructs.Kind.t *)

type locale = [ `EN | `FR | `Unknown of string ]
(** @canonical Constructs.Locale.t *)

(* Custom scalars. *)

type url = Url of string [@@unboxed]
(** @canonical Constructs.Url.t *)

(* Input objects. *)

type thing_filter = [ `ThingFilter ] Graphql_select.Input.t
(** @canonical Constructs.Thing_filter.t *)

type rename_input = [ `RenameInput ] Graphql_select.Input.t
(** @canonical Constructs.Rename_input.t *)

type event_filter = [ `EventFilter ] Graphql_select.Input.t
(** @canonical Constructs.Event_filter.t *)

type thing_ref = [ `ThingRef ] Graphql_select.Input.t
(** @canonical Constructs.Thing_ref.t *)
