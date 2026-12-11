(** The input object [ThingRef], which takes exactly one of its fields (@oneOf): a function for each builds it.

A thing, by one of its keys. *)

open Graphql_select

type t = Types.thing_ref

(** [id v] is the input object whose one field is [id], set to [v].

Its ID. *)
let id (v : _ Id.t) : t = Input.make [ Input.field "id" Id.jsont v ]

(** [name v] is the input object whose one field is [name], set to [v]. *)
let name (v : string) : t = Input.make [ Input.field "name" Jsont.string v ]

(** [kind v] is the input object whose one field is [kind], set to [v]. *)
let kind (v : Types.kind) : t = Input.make [ Input.field "kind" Kind.jsont v ]

(** [renamed v] is the input object whose one field is [renamed], set to [v].

The thing that this renaming targets. *)
let renamed (v : Types.rename_input) : t = Input.make [ Input.field "renamed" Input.jsont v ]

(** [tags v] is the input object whose one field is [tags], set to [v]. *)
let tags (v : string list) : t = Input.make [ Input.field "tags" (Jsont.list Jsont.string) v ]
