(** A GraphQL schema, as an introspection query returns it: the [__schema]
    object, alone or as the [data] of a response. *)

type type_ref =
  | Named of string
  | Non_null of type_ref
  | List of type_ref
      (** A reference to a GraphQL type, with its non-null and list wrappers. *)

type input_value = {
  name : string;
  description : string option;
  typ : type_ref;
  default : string option;  (** The default value, in GraphQL syntax. *)
}
(** An argument of a field or directive, or a field of an input object. *)

type field = {
  name : string;
  description : string option;
  args : input_value list;
  typ : type_ref;
  deprecated : string option;  (** The reason, if the field is deprecated. *)
}
(** A field of an object or interface type. *)

type enum_value = {
  name : string;
  description : string option;
  deprecated : string option;
}
(** A value of an enum type. *)

type kind =
  | Scalar
  | Object
  | Interface
  | Union
  | Enum
  | Input_object  (** The kind of a GraphQL type. *)

type full_type = {
  kind : kind;
  name : string;
  description : string option;
  fields : field list;
  input_fields : input_value list;
  interfaces : string list;
  possible_types : string list;
  enum_values : enum_value list;
  one_of : bool;
}
(** A type defined by the schema. *)

type directive = {
  name : string;
  description : string option;
  locations : string list;  (** Such as ["QUERY"] or ["FIELD"]. *)
  args : input_value list;
}
(** A directive defined by the schema. *)

type schema = {
  query : string option;
  mutation : string option;
  types : full_type list;
  directives : directive list;
}
(** A GraphQL schema. *)

val operation_directives : string -> schema -> directive list
(** [operation_directives location schema] is the directives of [schema]
    whose locations include [location], such as ["QUERY"] or ["MUTATION"]. *)

val of_json : Yojson.Safe.t -> schema
(** [of_json j] reads a schema from its introspection JSON, either
    [{"__schema": ...}] or [{"data": {"__schema": ...}}]. Raises [Failure]
    if the JSON is malformed. *)

val of_file : string -> schema
(** [of_file path] reads the introspection JSON in [path] with {!of_json}. *)
