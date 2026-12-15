(* graphql-select's error messages, with jsont styling its own (see dune):
   none holds an ANSI escape. *)
open Graphql_select

let styled s = String.contains s '\027'

let show name s =
  Printf.printf "%-24s %s: %s\n" name (if styled s then "STYLED" else "plain") s

(* A custom scalar whose values are objects: jsont adds the path to the
   member to its messages, styled. *)
type point = { x : int }

let point =
  Jsont.Object.map ~kind:"point" (fun x -> { x })
  |> Jsont.Object.mem "x" Jsont.int ~enc:(fun p ->
      if p.x < 0 then Jsont.Error.msg Jsont.Meta.none "negative" else p.x)
  |> Jsont.Object.finish

let where : (point, query) Selection.t =
  Field.scalar "where" "Point" Field.(non_null named) point

let () =
  Printf.printf "jsont styles its messages: %b\n"
    (match Jsont_bytesrw.decode_string point {|{"x": "a"}|} with
    | Error e -> styled e
    | Ok _ -> false);
  let data =
    Jsont_bytesrw.decode_string Jsont.json {|{"where": {"x": "a"}}|}
    |> Result.get_ok
  in
  (match
     Query.decode where
       { Response.data = Some data; errors = []; extensions = None }
   with
  | Ok _ -> print_endline "decoded?"
  | Error e -> show "a scalar" (Format.asprintf "%a" Error.pp e));
  let invalid name f =
    match f () with
    | _ -> Printf.printf "%-24s no error\n" name
    | exception Invalid_argument m -> show name m
  in
  invalid "an argument" (fun () ->
      Field.scalar
        ~args:[ Field.arg "at" "Point!" point { x = -1 } ]
        "near" "Int"
        Field.(non_null named)
        Jsont.int);
  invalid "an input field" (fun () ->
      Input.make [ Input.field "at" point { x = -1 } ]);
  invalid "a variable" (fun () ->
      Graphql_select_openapi.Document.var point { x = -1 })
