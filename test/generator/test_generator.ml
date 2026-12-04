(* The modules that graphql-gen wrote for constructs/schema.json, used: the
   documents of queries and of a mutation, and canned responses decoded.
   The schema's roots are named Root and Mut, its scalars are Cloudflare's
   (uint64 an int64, and a small [limit] an int), and it has a deprecated
   field, an interface, a union, an enum with lower-case values and one
   named Unknown, nested lists, a nesting input object, and names that
   would clash. *)

open Constructs
open Selection

let print_request (r : Graphql_select.Request.t) =
  print_string r.query;
  List.iter
    (fun (k, v) -> Printf.printf "  $%s = %s\n" k (Result.get_ok (Jsont_bytesrw.encode_string Jsont.json v)))
    r.variables

let decode q body =
  match Jsont_bytesrw.decode_string Graphql_select.Response.(reply_jsont Jsont.json) body with
  | Error e -> Error (`Decode ([], e))
  | Ok r -> Query.decode q r

let shape =
  let+ sides = Shape.sides
  and+ area = (Shape.area ~unit:"cm2" () [@ocaml.warning "-3"])
  and+ thing = Shape.on_thing Thing.name in
  (sides, area, thing)

let things =
  let filter =
    Thing_filter.(
      make ~date_geq:(2026, 12, 1) ~and_:[ make ~name:"a" (); make ~kind:`Small () ] ~limit:5L () |> clear_sel)
  in
  Query.things ~limit:10 ~filter ~order_by:[ `Date_ASC ]
    (let+ id = Thing.id
     and+ name = Thing.name
     and+ kind = Thing.type_
     and+ tags = Thing.tags
     and+ url = Thing.url
     and+ at = Thing.at in
     (id, name, kind, tags, url, at))

let search =
  Query.search ~text:"x" ~type_:(`Unknown "HUGE")
    (Search_result.cases ~thing:Thing.name ~list:(List_2.items |> map (fun _ -> "a list")) ~other:(fun t -> "other " ^ t) ())

let q =
  let+ things = things
  and+ search = search
  and+ matrix = Query.matrix
  and+ request = Query.request_2
  and+ shape = Query.shape ~sides:3L shape
  and+ old = (Query.old [@ocaml.warning "-3"]) in
  (things, search, matrix, request, shape, old)

let () =
  print_endline "== a query";
  print_request (Query.request q);
  let body =
    {|{"data":{"things":[{"id":"t1","name":"one","type":"date_ASC","tags":["a","b"],"url":"https://example.com","at":"2026-12-04T10:00:00Z"},
                         {"id":"t2","name":"two","type":"NEW","tags":[],"url":null,"at":null}],
              "search":[{"__typename":"Thing","name":"three"},{"__typename":"List","items":null},{"__typename":"Other"},null],
              "matrix":[[1,null],null],
              "request":"r",
              "shape":{"__typename":"Thing","sides":4,"area":1.5,"name":"four"},
              "old":null}}|}
  in
  match decode q body with
  | Error e -> Format.printf "failed: %a@." Graphql_select.Error.pp e
  | Ok (things, search, matrix, request, shape, old) ->
      List.iter
        (fun (id, name, kind, tags, url, at) ->
          Printf.printf "thing %s %s %s [%s] %s %s\n" (Id.to_string id) name
            (match kind with Some k -> Kind.to_string k | None -> "-")
            (String.concat "," tags)
            (match url with Some u -> Url.to_string u | None -> "-")
            (match at with Some t -> Ptime.to_rfc3339 t | None -> "-"))
        things;
      Printf.printf "search %s\n"
        (match search with
        | Some l -> String.concat "; " (List.map (function Some s -> s | None -> "null") l)
        | None -> "null");
      Printf.printf "matrix %s\n"
        (match matrix with
        | Some l ->
            String.concat "; "
              (List.map
                 (function
                   | Some l -> String.concat "," (List.map (function Some n -> Int64.to_string n | None -> "null") l)
                   | None -> "null")
                 l)
        | None -> "null");
      Printf.printf "request %s, old %s\n" (Option.value request ~default:"-") (Option.value old ~default:"-");
      match shape with
      | Some (sides, area, thing) ->
          Printf.printf "shape %Ld %s %s\n" sides
            (match area with Some a -> string_of_float a | None -> "-")
            (Option.value thing ~default:"-")
      | None -> print_endline "shape null"

let () =
  print_endline "== a mutation";
  print_request
    (Mutation.request
       (Mutation.rename ~input:Rename_input.(make ~id:(Id.of_string "t1") ~name:"new" () |> clear_note) Thing.name))
