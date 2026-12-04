(** The input object [IssueOrder].

Ways in which lists of issues can be ordered upon return. *)

open Graphql_select

type t = Types.issue_order

(** [make ()] is the input object with the fields given.

{ul
 {- [field]: The field in which to order issues by.}
 {- [direction]: The direction in which to order issues by the specified field.}} *)
let make ~field ~direction () : t =
  Input.make
    [
      Input.field "field" Issue_order_field.jsont field;
      Input.field "direction" Order_direction.jsont direction;
    ]
