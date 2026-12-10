(** The input object [EventFilter].

A dataset's filter: columns with comparisons, AND and OR. *)

open Graphql_select

type t = Types.event_filter

(** [make conditions] is the filter of the [conditions] on its columns, such as [Filter.eq c v], from the library's [Filter]. *)
let make : [ `EventFilter ] Filter.condition list -> t = Filter.make

(** The day of the event.

The schema's [date_gt], of another type, is not here. *)
let date : (Ptime.date, [ `Eq | `Geq | `Lt | `In ], [ `EventFilter ]) Filter.column = Filter.column "date" Scalar.date

let name : (string, Filter.text, [ `EventFilter ]) Filter.column = Filter.column "name" Jsont.string

let is_preview : (int, [ `Eq | `Neq | `In ], [ `EventFilter ]) Filter.column = Filter.column ~list:Filter.bytes "isPreview" Jsont.int

let tags : (string, Filter.array, [ `EventFilter ]) Filter.column = Filter.column "tags" Jsont.string

let kind : (Types.kind, [ `Eq | `Neq ], [ `EventFilter ]) Filter.column = Filter.column "kind" Kind.jsont
