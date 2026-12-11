(** The union [SearchResult].

A thing or a list. *)

open Graphql_select

type t = Types.search_result

(** [on_thing sel] is [sel] on the objects of type [Thing], and [None] on the others. *)
let on_thing (sel : ('a, Types.thing) Selection.t) : ('a option, t) Selection.t = Field.on "Thing" [ "Thing" ] sel

(** [on_list sel] is [sel] on the objects of type [List], and [None] on the others. *)
let on_list (sel : ('a, Types.list_2) Selection.t) : ('a option, t) Selection.t = Field.on "List" [ "List" ] sel

(** [on_shape sel] is [sel] on the objects that implement [Shape], and [None] on the others. *)
let on_shape (sel : ('a, Types.shape) Selection.t) : ('a option, t) Selection.t =
  Field.on "Shape" [ "Thing" ] sel

(** [cases ~other ()] gives, for each object, the value of the case of its type, or [other] of its [__typename] for the types without a case, such as those added to the union since. *)
let cases ?(thing : ('a, Types.thing) Selection.t option) ?(list : ('a, Types.list_2) Selection.t option) ~(other : string -> 'a) () : ('a, t) Selection.t =
  Field.cases ~other
    [ Option.map (Field.case "Thing" [ "Thing" ]) thing;
      Option.map (Field.case "List" [ "List" ]) list ]
