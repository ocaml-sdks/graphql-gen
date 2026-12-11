(* GraphQL over openapi-runtime's operations: see the interface. *)

module R = struct
  include Openapi_runtime
  include Openapi_runner
end
module S = Graphql_select
module Response = S.Response

let summary errors = String.concat "; " (List.map (Format.asprintf "%a" Response.pp_error) errors)

(* A reply; without data, its errors are a failure (the runners' error, so
   that the API's rules classify it: a rate limit, say). *)
let reply_jsont data =
  Jsont.map ~kind:"GraphQL response"
    ~dec:(fun (r : _ Response.reply) ->
      match r with
      | { data = None; errors = _ :: _ as errors } -> Jsont.Error.msg Jsont.Meta.none ("GraphQL errors: " ^ summary errors)
      | { data = None; errors = [] } -> Jsont.Error.msg Jsont.Meta.none "GraphQL response without data or errors"
      | r -> r)
    ~enc:Fun.id (Response.reply_jsont data)

let var codec v =
  match Jsont.Json.encode' codec v with
  | Ok j -> j
  | Error e -> invalid_arg ("Graphql_select_openapi.var: " ^ Openapi_runtime.json_error e)

let op ?base_url ?(path = "/graphql") ?operation_name ?(variables = []) ?idempotent ?mutation ~query data =
  (* A mutation is not sent again after a failure that may have been
     performed; a query is (a 502 or 504: GitHub's timeouts). Pacing
     spaces mutations only: a query, though a POST, is a read. *)
  let mutation = match mutation with Some b -> b | None -> S.Request.is_mutation query in
  let idempotent = match idempotent with Some b -> b | None -> not mutation in
  R.make ~meth:`POST ?base_url ~path ~idempotent ~mutation
    ~body:(R.Json_body (Jsont.json, S.Request.to_json { query; variables; operation_name }))
    ~response:(R.Json (reply_jsont data)) ()

let data (r : _ Response.reply) = match r with { data = Some d; errors = [] } -> Ok d | { errors; _ } -> Error errors
let errors_of_body body = match R.decode_json Response.errors_jsont body with Ok l -> l | Error _ -> []

let rec errors (e : R.error) =
  match e with
  | Unexpected { body; _ } -> errors_of_body body
  | Rate_limited { error; _ } -> errors error
  | _ -> []

let rate_limit_codes = R.Retry.graphql_rate_limit_codes
let classify = R.Retry.graphql_rate_limits

(* Selections. *)

type failure = [ S.Error.t | `Failed of R.error ]

(* A server error, such as GitHub's 502 after a 10 s timeout, is a failed
   request even when its body has GraphQL errors. *)
let failure (e : R.error) : failure =
  match e with
  | Unexpected { status; _ } when status < 500 -> ( match errors e with [] -> `Failed e | l -> `Rejected l)
  | _ -> `Failed e

let failure_errors : failure -> _ = function `Failed e -> errors e | #S.Error.t as e -> S.Error.errors e

let pp_failure ppf : failure -> unit = function
  | `Failed e -> Format.fprintf ppf "request failed: %a" R.pp_error e
  | #S.Error.t as e -> S.Error.pp ppf e

let selection_op ~prepare ~mutation ?base_url ?path ?compact ?operation_name sel =
  let (r : S.Request.t), decode = prepare ?compact ?operation_name sel in
  let o =
    op ?base_url ?path ?operation_name ~variables:r.variables ~idempotent:(not mutation) ~mutation ~query:r.query Jsont.json
  in
  match o.response with
  | R.Json c -> { o with response = R.Json (Jsont.map ~kind:"GraphQL response" ~dec:decode c) }

module Query = struct
  let op ?base_url ?path ?compact ?operation_name sel =
    selection_op ~prepare:S.Query.prepare ~mutation:false ?base_url ?path ?compact ?operation_name sel

  let batch_op ?base_url ?path ?compact ?operation_name qs =
    selection_op ~prepare:S.Query.prepare_batch ~mutation:false ?base_url ?path ?compact ?operation_name qs
end

module Mutation = struct
  let op ?base_url ?path ?compact ?operation_name sel =
    selection_op ~prepare:S.Mutation.prepare ~mutation:true ?base_url ?path ?compact ?operation_name sel
end

let result = function
  | Ok (Ok v) -> Ok v
  | Ok (Error (#S.Error.t as e)) -> Error (e :> failure)
  | Error e -> Error (failure e)

module Make (Runner : R.RUNNER) = struct
  let ( let* ) = Runner.Io.bind
  let run client op = Runner.Io.map result (Runner.run client op)
  let query client ?base_url ?path ?compact ?operation_name q = run client (Query.op ?base_url ?path ?compact ?operation_name q)

  let mutation client ?base_url ?path ?compact ?operation_name m =
    run client (Mutation.op ?base_url ?path ?compact ?operation_name m)

  let fold_connection client ?base_url ?path ?operation_name ?(variables = []) ?(cursor = "after") ~query data ~connection
      f acc =
    let rec page after acc =
      let variables =
        List.filter (fun (k, _) -> k <> cursor) variables
        @ match after with Some c -> [ (cursor, Jsont.Json.string c) ] | None -> []
      in
      let* r = Runner.run client (op ?base_url ?path ?operation_name ~variables ~query data) in
      match r with
      | Error e -> Runner.Io.return (Error (`Request e))
      | Ok { Response.errors = _ :: _ as errors; _ } -> Runner.Io.return (Error (`Graphql errors))
      | Ok { data = None; errors = [] } -> Runner.Io.return (Ok acc)
      | Ok { data = Some d; errors = [] } -> (
          let items, (info : S.Connection.page_info) = connection d in
          let* acc = f acc items in
          match info with
          | { has_next_page = true; end_cursor = Some c } when Some c <> after -> page (Some c) acc
          | _ -> Runner.Io.return (Ok acc))
    in
    page (List.find_map (fun (k, v) -> if k = cursor then Jsont.Json.decode Jsont.string v |> Result.to_option else None) variables) acc

  let fold_pages client ?base_url ?path ?compact ?operation_name ?after page_query f acc =
    let rec page after acc =
      let* r = run client (Query.op ?base_url ?path ?compact ?operation_name (page_query after)) in
      match r with
      | Error e -> Runner.Io.return (Error e)
      | Ok (items, (info : S.Connection.page_info)) -> (
          let* acc = f acc items in
          match info with
          | { has_next_page = true; end_cursor = Some c } when Some c <> after -> page (Some c) acc
          | _ -> Runner.Io.return (Ok acc))
    in
    page after acc

  let fold_next client ?base_url ?path ?compact ?operation_name (p : _ S.Page.t) f acc =
    let rec go (p : _ S.Page.t) acc =
      let* acc = f acc p.items in
      match p.next with
      | None -> Runner.Io.return (Ok acc)
      | Some q -> (
          let* r = query client ?base_url ?path ?compact ?operation_name q in
          match r with Error e -> Runner.Io.return (Error e) | Ok p -> go p acc)
    in
    go p acc

  let drain client ?base_url ?path ?compact ?operation_name p =
    let* r =
      fold_next client ?base_url ?path ?compact ?operation_name p (fun acc l -> Runner.Io.return (List.rev_append l acc)) []
    in
    Runner.Io.return (Result.map List.rev r)

  (* A failure of a whole batch that one of its queries may cause, and that
     the batch's halves may not: a document that the server rejects, for
     example because it costs too much, errors that no query owns, and a
     gateway's timeout. *)
  let split_on : failure -> bool = function
    | `Rejected _ | `Field ([], _) -> true
    | `Failed (Unexpected { status = 502 | 504; _ }) -> true
    | _ -> false

  let drain_all client ?base_url ?path ?compact ?operation_name ?(batch = 10) (pages : _ S.Page.t list) =
    if batch < 1 then invalid_arg "Graphql_select_openapi.drain_all: batch < 1";
    let pages = Array.of_list pages in
    let n = Array.length pages in
    (* The pages of each, last first; its next query; its failure. *)
    let got = Array.map (fun (p : _ S.Page.t) -> [ p.items ]) pages in
    let next = Array.map (fun (p : _ S.Page.t) -> p.next) pages in
    let failed = Array.make n None in
    let fail i e =
      failed.(i) <- Some e;
      next.(i) <- None
    in
    let rec send group =
      let* r = run client (Query.batch_op ?base_url ?path ?compact ?operation_name (List.map (fun i -> Option.get next.(i)) group)) in
      match r with
      | Ok results ->
          List.iter2
            (fun i -> function
              | Ok (p : _ S.Page.t) ->
                  got.(i) <- p.items :: got.(i);
                  next.(i) <- p.next
              | Error e -> fail i (e :> failure))
            group results;
          Runner.Io.return ()
      | Error e when List.length group > 1 && split_on e ->
          let a = List.filteri (fun k _ -> k < List.length group / 2) group in
          let b = List.filteri (fun k _ -> k >= List.length group / 2) group in
          let* () = send a in
          send b
      | Error e ->
          List.iter (fun i -> fail i e) group;
          Runner.Io.return ()
    in
    let rec chunks = function
      | [] -> Runner.Io.return ()
      | l ->
          let group = List.filteri (fun k _ -> k < batch) l and rest = List.filteri (fun k _ -> k >= batch) l in
          let* () = send group in
          chunks rest
    in
    let rec rounds () =
      match List.filter (fun i -> next.(i) <> None) (List.init n Fun.id) with
      | [] ->
          Runner.Io.return
            (List.init n (fun i ->
                 match failed.(i) with Some e -> Error e | None -> Ok (List.concat (List.rev got.(i)))))
      | pending ->
          (* A request for the queries of each set of directives of the
             operation: those of a country's prices apart from the others. *)
          let keyed = List.map (fun i -> (S.Query.directives_key (Option.get next.(i)), i)) pending in
          let keys = List.sort_uniq compare (List.map fst keyed) in
          let* () =
            List.fold_left
              (fun acc k ->
                let* () = acc in
                chunks (List.filter_map (fun (k', i) -> if k' = k then Some i else None) keyed))
              (Runner.Io.return ()) keys
          in
          rounds ()
    in
    rounds ()

  let lookup client ?base_url ?path ?compact ?operation_name ?(batch = 100) nodes ids =
    if batch < 1 then invalid_arg "Graphql_select_openapi.lookup: batch < 1";
    (* Each ID once, in the order of its first occurrence. *)
    let seen = Hashtbl.create 64 in
    let distinct =
      List.filter
        (fun id ->
          let k = S.Id.to_string id in
          (not (Hashtbl.mem seen k)) && (Hashtbl.add seen k (); true))
        ids
    in
    let results = Hashtbl.create 64 in
    let set id r = Hashtbl.replace results (S.Id.to_string id) r in
    let rec send chunk =
      let* r = query client ?base_url ?path ?compact ?operation_name (nodes chunk) in
      match r with
      | Ok l when List.length l = List.length chunk ->
          List.iter2 (fun id r -> set id (Result.map_error (fun e -> (e :> failure)) r)) chunk l;
          Runner.Io.return ()
      | Ok l ->
          let e = `Decode ([], Printf.sprintf "nodes: %d values for %d IDs" (List.length l) (List.length chunk)) in
          List.iter (fun id -> set id (Error e)) chunk;
          Runner.Io.return ()
      | Error e when List.length chunk > 1 && split_on e ->
          let half = List.length chunk / 2 in
          let* () = send (List.filteri (fun k _ -> k < half) chunk) in
          send (List.filteri (fun k _ -> k >= half) chunk)
      | Error e ->
          List.iter (fun id -> set id (Error e)) chunk;
          Runner.Io.return ()
    in
    let rec chunks = function
      | [] -> Runner.Io.return (List.map (fun id -> Hashtbl.find results (S.Id.to_string id)) ids)
      | l ->
          let* () = send (List.filteri (fun k _ -> k < batch) l) in
          chunks (List.filteri (fun k _ -> k >= batch) l)
    in
    chunks distinct
end
