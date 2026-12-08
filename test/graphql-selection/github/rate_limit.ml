(** The object type [RateLimit].

Represents the client's rate limit. *)

open Graphql_select

type t = Types.rate_limit

(** The point cost for the current query counting against the rate limit. *)
let cost : (int, t) Selection.t =
  Field.scalar "cost" "Int" Field.(non_null named) Scalar.small_int

(** The maximum number of points the client is permitted to consume in a 60 minute window. *)
let limit : (int, t) Selection.t =
  Field.scalar "limit" "Int" Field.(non_null named) Scalar.small_int

(** The maximum number of nodes this query may return *)
let node_count : (int, t) Selection.t =
  Field.scalar "nodeCount" "Int" Field.(non_null named) Scalar.small_int

(** The number of points remaining in the current rate limit window. *)
let remaining : (int, t) Selection.t =
  Field.scalar "remaining" "Int" Field.(non_null named) Scalar.small_int

(** The time at which the current rate limit window resets in UTC epoch seconds. *)
let reset_at : (Ptime.t, t) Selection.t =
  Field.scalar "resetAt" "DateTime" Field.(non_null named) Scalar.date_time

(** The number of points used in the current rate limit window. *)
let used : (int, t) Selection.t =
  Field.scalar "used" "Int" Field.(non_null named) Scalar.small_int
