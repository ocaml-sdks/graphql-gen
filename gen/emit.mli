(** Emit OCaml modules for [graphql-select] from a GraphQL schema. *)

val files :
  Profile.t -> library:string -> Introspection.schema -> (string * string) list
(** [files profile ~library schema] is the generated files of [schema] as
    [(filename, contents)] pairs, in a stable order. [library] is the
    generated library's name, used for [@canonical] tags in [Types]. *)
