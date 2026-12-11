(* A GraphQL schema, as an introspection query returns it: the [__schema]
   object, alone or as the [data] of a response. *)

type type_ref = Named of string | Non_null of type_ref | List of type_ref

type input_value = {
  name : string;
  description : string option;
  typ : type_ref;
  default : string option;  (** The default value, in GraphQL syntax. *)
}

type field = {
  name : string;
  description : string option;
  args : input_value list;
  typ : type_ref;
  deprecated : string option;  (** The reason, if the field is deprecated. *)
}

type enum_value = {
  name : string;
  description : string option;
  deprecated : string option;
}

type kind = Scalar | Object | Interface | Union | Enum | Input_object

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

type directive = {
  name : string;
  description : string option;
  locations : string list;  (** Such as ["QUERY"] or ["FIELD"]. *)
  args : input_value list;
}

type schema = {
  query : string option;
  mutation : string option;
  types : full_type list;
  directives : directive list;
}

let member k = function
  | `Assoc l -> ( try List.assoc k l with Not_found -> `Null)
  | _ -> `Null

let str_opt = function `String s -> Some s | _ -> None

let str j =
  match j with
  | `String s -> s
  | _ -> failwith "introspection: a name is not a string"

let list f = function
  | `List l -> List.map f l
  | `Null -> []
  | _ -> failwith "introspection: not a list"

let bool = function `Bool b -> b | _ -> false

let rec type_ref j =
  match str (member "kind" j) with
  | "NON_NULL" -> Non_null (type_ref (member "ofType" j))
  | "LIST" -> List (type_ref (member "ofType" j))
  | _ -> Named (str (member "name" j))

let deprecation j =
  if bool (member "isDeprecated" j) then
    Some
      (match str_opt (member "deprecationReason" j) with
      | Some r -> r
      | None -> "Deprecated.")
  else None

let input_value j : input_value =
  {
    name = str (member "name" j);
    description = str_opt (member "description" j);
    typ = type_ref (member "type" j);
    default = str_opt (member "defaultValue" j);
  }

let field j : field =
  {
    name = str (member "name" j);
    description = str_opt (member "description" j);
    args = list input_value (member "args" j);
    typ = type_ref (member "type" j);
    deprecated = deprecation j;
  }

let enum_value j : enum_value =
  {
    name = str (member "name" j);
    description = str_opt (member "description" j);
    deprecated = deprecation j;
  }

let kind = function
  | "SCALAR" -> Scalar
  | "OBJECT" -> Object
  | "INTERFACE" -> Interface
  | "UNION" -> Union
  | "ENUM" -> Enum
  | "INPUT_OBJECT" -> Input_object
  | k -> failwith ("introspection: unknown kind " ^ k)

let full_type j =
  let names k = list (fun j -> str (member "name" j)) (member k j) in
  {
    kind = kind (str (member "kind" j));
    name = str (member "name" j);
    description = str_opt (member "description" j);
    fields = list field (member "fields" j);
    input_fields = list input_value (member "inputFields" j);
    interfaces = names "interfaces";
    possible_types = names "possibleTypes";
    enum_values = list enum_value (member "enumValues" j);
    one_of = bool (member "isOneOf" j);
  }

let directive j : directive =
  {
    name = str (member "name" j);
    description = str_opt (member "description" j);
    locations = list str (member "locations" j);
    args = list input_value (member "args" j);
  }

(* The directives of an operation: those whose locations include
   [location], ["QUERY"] or ["MUTATION"]. *)
let operation_directives location (s : schema) =
  List.filter
    (fun (d : directive) -> List.mem location d.locations)
    s.directives

let of_json j =
  let s =
    match member "__schema" j with
    | `Null -> (
        match member "__schema" (member "data" j) with
        | `Null -> failwith "introspection: no __schema, nor data.__schema"
        | s -> s)
    | s -> s
  in
  let root k = str_opt (member "name" (member k s)) in
  {
    query = root "queryType";
    mutation = root "mutationType";
    types = list full_type (member "types" s);
    directives = list directive (member "directives" s);
  }

let of_file path = of_json (Yojson.Safe.from_file path)
