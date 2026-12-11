(* The modules that graphql-gen wrote for constructs/schema.json, used: the
   documents of queries and of a mutation, and canned responses decoded.
   The schema's roots are named Root and Mut, its scalars are Cloudflare's
   (uint64 an int64, and a small [limit] an int), and it has a deprecated
   field, an interface, a union, an enum with lower-case values and one
   named Unknown, an order (ThingOrder), nested lists, a nesting input
   object, a @oneOf input object, names that would clash, and connections: one under the root, one deprecated, and one
   under an object that the root cannot fetch, which has no [_paged]
   variant since the schema has no [node] field. *)

open Constructs
open Selection

let print_request (r : Graphql_select.Request.t) =
  print_string r.query;
  List.iter
    (fun (k, v) ->
      Printf.printf "  $%s = %s\n" k
        (Result.get_ok (Jsont_bytesrw.encode_string Jsont.json v)))
    r.variables

let decode q body =
  match
    Jsont_bytesrw.decode_string
      Graphql_select.Response.(reply_jsont Jsont.json)
      body
  with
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
      make ~date_geq:(2026, 12, 1)
        ~and_:[ make ~name:"a" (); make ~kind:`Small () ]
        ~limit:5 ()
      |> clear_sel)
  in
  Query.things ~limit:10 ~filter
    ~order_by:[ Order.desc Thing_order.date ]
    (let+ id = Thing.id
     and+ name = Thing.name
     and+ kind = Thing.type_
     and+ tags = Thing.tags
     and+ url = Thing.url
     and+ at = Thing.at in
     (id, name, kind, tags, url, at))

let search =
  Query.search ~text:"x" ~type_:(`Unknown "HUGE")
    (Search_result.cases ~thing:Thing.name
       ~list:(List_2.items |> map (fun _ -> "a list"))
       ~other:(fun t -> "other " ^ t)
       ())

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
  | Ok (things, search, matrix, request, shape, old) -> (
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
        | Some l ->
            String.concat "; "
              (List.map (function Some s -> s | None -> "null") l)
        | None -> "null");
      Printf.printf "matrix %s\n"
        (match matrix with
        | Some l ->
            String.concat "; "
              (List.map
                 (function
                   | Some l ->
                       String.concat ","
                         (List.map
                            (function
                              | Some n -> Int64.to_string n | None -> "null")
                            l)
                   | None -> "null")
                 l)
        | None -> "null");
      Printf.printf "request %s, old %s\n"
        (Option.value request ~default:"-")
        (Option.value old ~default:"-");
      match shape with
      | Some (sides, area, thing) ->
          Printf.printf "shape %Ld %s %s\n" sides
            (match area with Some a -> string_of_float a | None -> "-")
            (Option.value thing ~default:"-")
      | None -> print_endline "shape null")

let () =
  print_endline "== a mutation";
  print_request
    (Mutation.request
       (Mutation.rename
          ~input:
            Rename_input.(
              make ~id:(Id.of_string "t1") ~name:"new" () |> clear_note)
          Thing.name))

(* A type condition on an interface (Shape) under a union whose members
   implement it, or some of them: Some for a Thing, None for the others. *)
let () =
  print_endline "== a type condition on an interface, in a union";
  let q =
    Query.search ~text:"x"
      (let+ sides = Search_result.on_shape Shape.sides
       and+ name = Search_result.on_thing Thing.name in
       (sides, name))
  in
  print_request (Query.request q);
  match
    decode q
      {|{"data":{"search":[{"__typename":"Thing","sides":4,"name":"four"},{"__typename":"List"},{"__typename":"Other"}]}}|}
  with
  | Error e -> Format.printf "failed: %a@." Graphql_select.Error.pp e
  | Ok None -> print_endline "null"
  | Ok (Some l) ->
      List.iter
        (function
          | None -> print_endline "  null"
          | Some (sides, name) ->
              Printf.printf "  sides %s, name %s\n"
                (match sides with Some n -> Int64.to_string n | None -> "-")
                (Option.value name ~default:"-"))
        l

(* A @oneOf input object (ThingRef): a function for each field, which
   gives an object of that field alone, as an argument and inside another
   input object. *)
let () =
  print_endline "== @oneOf inputs";
  print_request
    (Query.request
       (Query.thing_by ~ref:(Thing_ref.id (Id.of_string "t1")) Thing.name));
  print_request
    (Query.request
       (Query.thing_by ~ref:(Thing_ref.tags [ "a"; "b" ]) Thing.name));
  print_request
    (Mutation.request
       (Mutation.rename
          ~input:
            (Rename_input.make ~id:(Id.of_string "t1") ~name:"new"
               ~target:
                 (Thing_ref.renamed
                    (Rename_input.make ~id:(Id.of_string "t2") ~name:"old" ()))
               ())
          Thing.name))

(* A connection of the root that may be null, page by page: null is an
   empty page, the last one. *)
let () =
  print_endline "== pages under the root";
  let q = Query.all_things_paged ~first:2 Thing.name in
  print_request (Query.request q);
  List.iter
    (fun body ->
      match decode q body with
      | Error e -> Format.printf "failed: %a@." Graphql_select.Error.pp e
      | Ok (p : _ Page.t) ->
          Printf.printf "[%s], %s\n"
            (String.concat ", " p.items)
            (match p.next with
            | None -> "the last page"
            | Some next -> (
                match List.assoc_opt "after" (Query.request next).variables with
                | Some a ->
                    "next after "
                    ^ Result.get_ok (Jsont_bytesrw.encode_string Jsont.json a)
                | None -> "next?")))
    [
      {|{"data":{"allThings":{"nodes":[{"name":"one"},{"name":"two"}],"pageInfo":{"hasNextPage":true,"endCursor":"c2"}}}}|};
      {|{"data":{"allThings":null}}|};
    ]

(* A dataset's filter, as Cloudflare's: a column per field, each with the
   comparisons that the schema has for it, an array column, a uint8 one
   whose [_in] takes bytes in base64, and AND and OR. [Filter.like
   Event_filter.date] would not compile, nor [Filter.gt Event_filter.date],
   whose [date_gt] has another type. *)
let () =
  print_endline "== a filter";
  let filter =
    Event_filter.(
      make
        Filter.
          [
            geq date (2026, 12, 1);
            lt date (2026, 12, 8);
            in_ name [ "a"; "b" ];
            ilike name "worker%";
            neq is_preview 1;
            in_ is_preview [ 0; 1 ];
            hasany tags [ "x"; "y" ];
            isempty tags false;
            or_ [ [ eq kind `Small ]; [ neq kind `Small; notin name [ "c" ] ] ];
          ])
  in
  print_request (Query.request (Query.events ~filter))
