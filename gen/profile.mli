(** What differs between GraphQL APIs: how their custom scalars map to OCaml
    types, and which integers are small enough for an [int]. *)

type scalar = {
  typ : string;  (** The OCaml type, such as ["Ptime.t"]. *)
  codec : string;  (** Its codec, such as ["Scalar.date_time"]. *)
}
(** How a custom scalar maps to an existing OCaml type and codec. *)

type t = {
  name : string;
  scalars : (string * scalar) list;
      (** Custom scalars that map to existing types. Each of the others
          gets a type of its own, a string: [type uri = Uri of string]. *)
  small : string -> bool;
      (** The arguments, input fields and fields that are small by nature,
          by name, such as [first]: an [int] rather than an [int64], when
          their type is in [small_scalars]. *)
  small_scalars : string list;
  filters : bool;
      (** Whether input objects that compare columns, as Cloudflare's
          filters ([date], [date_geq], [date_in], ...), get a column per
          field ([Graphql_select.Filter]) rather than an argument of [make]
          per comparison. *)
}
(** A profile for code generation. *)

val default : t
(** The default profile: custom scalars keep types of their own, and
    [first] and [last] are [int]s. *)

val github : t
(** Profile for GitHub's GraphQL API. *)

val cloudflare : t
(** Profile for Cloudflare's GraphQL Analytics API, with column filters
    and orders enabled. *)

val shopify : t
(** Profile for Shopify's Admin GraphQL API. *)

val all : t list
(** All built-in profiles. *)

val find : string -> t option
(** [find name] is the built-in profile named [name], if any. *)
