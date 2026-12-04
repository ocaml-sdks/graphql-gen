(** The object type [Label].

A label for categorizing Issues, Pull Requests, Milestones, or Discussions with a given Repository. *)

open Graphql_select

type t = Types.label

(** Identifies the label color. *)
let color : (string, t) Selection.t =
  Field.scalar "color" "String" Field.(non_null named) Jsont.string

(** A brief description of this label. *)
let description : (string option, t) Selection.t =
  Field.scalar "description" "String" Field.named Jsont.string

(** The Node ID of the Label object *)
let id : (t Id.t, t) Selection.t =
  Field.scalar "id" "ID" Field.(non_null named) Id.jsont

(** Identifies the label name. *)
let name : (string, t) Selection.t =
  Field.scalar "name" "String" Field.(non_null named) Jsont.string
