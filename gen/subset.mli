(** A part of a schema, for a library of the types that a program uses
    rather than all of them.

    A keep list names types and, for each, the fields to keep. A type may
    appear more than once, and its fields are combined. The part
    of the schema is what is reachable from the root of queries and from
    the types the list names, through the types of the fields kept, of
    their arguments and of input objects' fields. A type that the list
    names keeps the fields it names, or all of them if an entry names none;
    another type keeps all its fields. The root of mutations is kept only
    if the list names it or a field reaches it. The members of unions and
    the types that implement interfaces are kept only if something else
    reaches them: the [on_<type>] functions of the others are left
    out. *)

type t = (string * string list) list
(** Each type that the list names, with the fields it keeps. *)

val of_string : string -> t
(** [of_string s] reads a keep list, one type per line, followed by the
    fields it keeps, separated by spaces, such as
    ["account accountTag workersInvocationsAdaptive"]. A [#] starts a
    comment. *)

val of_file : string -> t
(** [of_file f] reads the keep list in the file [f]. *)

val apply : t -> Introspection.schema -> Introspection.schema
(** [apply keep schema] is the part of [schema] that [keep] describes.
    Raises [Failure] if [keep] names a type or a field that [schema] does
    not have. *)
