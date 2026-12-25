(* GraphQL over openapi-runtime's operations: see the interface. *)

module R = struct
  include Openapi_runtime
  include Openapi_runner
end

module S = Graphql_select
module Response = S.Response

let summary errors =
  String.concat "; " (List.map (Format.asprintf "%a" Response.pp_error) errors)

(* A reply; without data, its errors are a failure (the runners' error, so
   that the API's rules classify it: a rate limit, say). [on_extensions]
   sees the reply's extensions in either case: Shopify's cost comes with
   its throttled queries too. *)
let reply_jsont ?on_extensions data =
  Jsont.map ~kind:"GraphQL response"
    ~dec:(fun (r : _ Response.reply) ->
      (match (on_extensions, r.extensions) with
      | Some f, Some e -> f e
      | _ -> ());
      match r with
      | { data = None; errors = _ :: _ as errors; _ } ->
          Jsont.Error.msg Jsont.Meta.none ("GraphQL errors: " ^ summary errors)
      | { data = None; errors = []; _ } ->
          Jsont.Error.msg Jsont.Meta.none
            "GraphQL response without data or errors"
      | r -> r)
    ~enc:Fun.id
    (Response.reply_jsont data)

(* Documents written by hand. *)
module Document = struct
  let var codec v =
    match
      Openapi_runtime.Tagged.protect (fun () -> Jsont.Json.encode' codec v)
    with
    | Ok j -> j
    | Error e ->
        invalid_arg
          ("Graphql_select_openapi.Document.var: "
          ^ Openapi_runtime.json_error e)

  let op_with ?on_extensions ?base_url ?(path = "/graphql") ?operation_name
      ?(variables = []) ?idempotent ?mutation ~query data =
    (* A mutation is not sent again after a failure that may have been
       performed; a query is (a 502 or 504: GitHub's timeouts). Pacing
       spaces mutations only: a query, though a POST, is a read. *)
    let mutation =
      match mutation with Some b -> b | None -> S.Request.is_mutation query
    in
    let idempotent =
      match idempotent with Some b -> b | None -> not mutation
    in
    R.make ~meth:`POST ?base_url ~path ~idempotent ~mutation
      ~body:
        (R.Json_body
           (Jsont.json, S.Request.to_json { query; variables; operation_name }))
      ~response:(R.Json (reply_jsont ?on_extensions data))
      ()

  let op ?base_url ?path ?operation_name ?variables ?idempotent ?mutation ~query
      data =
    op_with ?base_url ?path ?operation_name ?variables ?idempotent ?mutation
      ~query data

  let data (r : _ Response.reply) =
    match r with
    | { data = Some d; errors = []; _ } -> Ok d
    | { errors; _ } -> Error errors

  let errors_of_body body =
    match R.decode_json Response.errors_jsont body with
    | Ok l -> l
    | Error _ -> []

  let rec errors (e : R.error) =
    match e with
    | Unexpected { body; _ } -> errors_of_body body
    | Rate_limited { error; _ } -> errors error
    | _ -> []
end

let rate_limit_codes = R.Retry.graphql_rate_limit_codes
let classify = R.Retry.graphql_rate_limits

(* Selections. *)

module Budget = struct
  type t = {
    remaining : float;
    limit : float option;
    reset : float option;
    restore_rate : float option;
    cost : float option;
  }

  let number v =
    let v = String.trim v in
    if
      v <> ""
      && v.[0] <> '.'
      && String.for_all (fun c -> (c >= '0' && c <= '9') || c = '.') v
    then float_of_string_opt v
    else None

  let of_headers headers =
    let get name =
      List.find_map
        (fun (k, v) ->
          if String.lowercase_ascii k = name then number v else None)
        headers
    in
    let ms = Option.map (fun r -> r /. 1000.) in
    let budget ?cost ~reset prefix =
      Option.map
        (fun remaining ->
          {
            remaining;
            limit = get (prefix ^ "limit");
            reset = reset (get (prefix ^ "reset"));
            restore_rate = None;
            cost;
          })
        (get (prefix ^ "remaining"))
    in
    (* Linear's points, then its requests, with resets in milliseconds
       since the epoch; then GitHub's, in seconds. *)
    match
      budget ?cost:(get "x-complexity") ~reset:ms "x-ratelimit-complexity-"
    with
    | Some b -> Some b
    | None -> (
        match budget ~reset:ms "x-ratelimit-requests-" with
        | Some b -> Some b
        | None -> budget ~reset:Fun.id "x-ratelimit-")

  let of_extensions json =
    let mem k = function
      | Jsont.Object (mems, _) -> Option.map snd (Jsont.Json.find_mem k mems)
      | _ -> None
    in
    let num k j =
      match Option.bind j (mem k) with
      | Some (Jsont.Number (n, _)) -> Some n
      | _ -> None
    in
    let cost = mem "cost" json in
    let throttle = Option.bind cost (mem "throttleStatus") in
    Option.map
      (fun remaining ->
        {
          remaining;
          limit = num "maximumAvailable" throttle;
          reset = None;
          restore_rate = num "restoreRate" throttle;
          cost =
            (match num "actualQueryCost" cost with
            | Some c -> Some c
            | None -> num "requestedQueryCost" cost);
        })
      (num "currentlyAvailable" throttle)
end

module Failure = struct
  type t = [ S.Error.t | `Failed of R.error | `Page_limit of int ]

  (* A server error, such as GitHub's 502 after a 10 s timeout, or an
     authentication or authorization error (401, 403), is a failed request
     even when its body has GraphQL errors: only 2xx and 400 responses are
     GraphQL rejections. *)
  let of_error (e : R.error) : t =
    match e with
    | Unexpected { status; _ }
      when (status >= 200 && status < 300) || status = 400 -> (
        match Document.errors e with [] -> `Failed e | l -> `Rejected l)
    | _ -> `Failed e

  let errors : t -> _ = function
    | `Failed e -> Document.errors e
    | `Page_limit _ -> []
    | #S.Error.t as e -> S.Error.errors e

  let pp ppf : t -> unit = function
    | `Failed e -> Format.fprintf ppf "request failed: %a" R.pp_error e
    | `Page_limit n -> Format.fprintf ppf "more pages than the limit, %d" n
    | #S.Error.t as e -> S.Error.pp ppf e
end

type failure = Failure.t

let selection_op ?on_extensions ~prepare ~mutation ?base_url ?path ?compact
    ?operation_name sel =
  let (r : S.Request.t), decode = prepare ?compact ?operation_name sel in
  let o =
    Document.op_with ?on_extensions ?base_url ?path ?operation_name
      ~variables:r.variables ~idempotent:(not mutation) ~mutation ~query:r.query
      Jsont.json
  in
  match o.response with
  | R.Json c ->
      {
        o with
        response = R.Json (Jsont.map ~kind:"GraphQL response" ~dec:decode c);
      }

module Query = struct
  let op ?base_url ?path ?compact ?operation_name sel =
    selection_op ~prepare:S.Query.prepare ~mutation:false ?base_url ?path
      ?compact ?operation_name sel

  let batch_op ?base_url ?path ?compact ?operation_name qs =
    selection_op ~prepare:S.Query.prepare_batch ~mutation:false ?base_url ?path
      ?compact ?operation_name qs
end

module Mutation = struct
  let op ?base_url ?path ?compact ?operation_name sel =
    selection_op ~prepare:S.Mutation.prepare ~mutation:true ?base_url ?path
      ?compact ?operation_name sel
end

let result = function
  | Ok (Ok v) -> Ok v
  | Ok (Error (#S.Error.t as e)) -> Error (e :> failure)
  | Error e -> Error (Failure.of_error e)

(* Fetches, in rounds. A computation is done, failed, or blocked on the
   requests of a round, with what follows once their results are in. *)
module Fetch = struct
  type build =
    string list -> ((unit -> unit) S.Query.t * (failure -> unit)) option

  type slots = {
    table : (int, exn * build) Hashtbl.t;
    mutable order : int list;
  }

  type request =
    | Query : 'a S.Query.t * (('a, failure) result -> unit) -> request
    | Node : {
        key : string;
        id : string;
        register : slots -> unit;
        estimate : string list -> S.Cost.t -> int;
      }
        -> request

  (* Where a run of a computation is: done, failed, or blocked on the
     requests of a round, with what follows once their results are in. *)
  type 'a step =
    | Done of 'a
    | Failed of failure
    | Blocked of request list * (unit -> 'a step)

  (* A computation makes its steps when a run starts, so that the cells
     that receive the results of its requests are the run's own: the
     same value can run twice, or twice at once. *)
  type 'a t = unit -> 'a step

  let return v () = Done v
  let fail e () = Failed e

  let rec map_step f = function
    | Done v -> Done (f v)
    | Failed e -> Failed e
    | Blocked (r, k) -> Blocked (r, fun () -> map_step f (k ()))

  let map f t () = map_step f (t ())

  let rec bind_step t f =
    match t with
    | Done v -> f v
    | Failed e -> Failed e
    | Blocked (r, k) -> Blocked (r, fun () -> bind_step (k ()) f)

  let bind t f () = bind_step (t ()) (fun v -> f v ())

  let rec catch_step = function
    | Done v -> Done (Ok v)
    | Failed e -> Done (Error e)
    | Blocked (r, k) -> Blocked (r, fun () -> catch_step (k ()))

  let catch t () = catch_step (t ())

  (* The requests of all that are blocked go in one round. A failure fails
     the whole at once: what the others would still fetch is not needed. *)
  let rec all_steps l =
    match List.find_map (function Failed e -> Some e | _ -> None) l with
    | Some e -> Failed e
    | None ->
        if List.for_all (function Done _ -> true | _ -> false) l then
          Done (List.map (function Done v -> v | _ -> assert false) l)
        else
          Blocked
            ( List.concat_map (function Blocked (r, _) -> r | _ -> []) l,
              fun () ->
                all_steps
                  (List.map (function Blocked (_, k) -> k () | t -> t) l) )

  let all l () = all_steps (List.map (fun t -> t ()) l)

  let rec both_steps a b =
    match (a, b) with
    | Failed e, _ | _, Failed e -> Failed e
    | Done x, Done y -> Done (x, y)
    | Done x, Blocked (r, k) -> Blocked (r, fun () -> both_steps (Done x) (k ()))
    | Blocked (r, k), Done y -> Blocked (r, fun () -> both_steps (k ()) (Done y))
    | Blocked (r, k), Blocked (r', k') ->
        Blocked (r @ r', fun () -> both_steps (k ()) (k' ()))

  let both a b () = both_steps (a ()) (b ())
  let map_p f l = all (List.map f l)

  (* What a request gives, once its round is over. *)
  let await cell =
    match !cell with
    | Some (Ok v) -> Done v
    | Some (Error e) -> Failed e
    | None ->
        Failed
          (`Decode
             ([], "Graphql_select_openapi.Fetch: a request without a result"))

  let fetch q () =
    let cell = ref None in
    Blocked ([ Query (q, fun r -> cell := Some r) ], fun () -> await cell)

  (* Lookups of the same document and variables, IDs aside, go in one
     [nodes] field: the text of the lookup without IDs, and its variables. *)
  let key nodes =
    let (r : S.Request.t) = S.Query.request (nodes []) in
    String.concat "\n"
      (r.query
      :: List.map
           (fun (k, v) -> k ^ "=" ^ Format.asprintf "%a" Jsont.pp_json v)
           r.variables)

  let next_lid = Atomic.make 0

  (* Partially applying [fetch_node nodes] once shares both [key] and a
     per-round decoding slot across all IDs, so each chunk is decoded once
     rather than once per ID, without any shared mutable state across runs. *)
  let fetch_node (type k a)
      (nodes :
        k S.Id.t list ->
        ((a option, S.Error.t) result list, S.query) S.Selection.t) =
    let lid = Atomic.fetch_and_add next_lid 1 in
    let key = key nodes in
    let estimate chunk cost =
      S.Cost.estimate cost (nodes (List.map S.Id.of_string chunk))
    in
    let module Tag = struct
      type entry = string * ((a option, failure) result -> unit)

      exception Slot of entry list ref
    end in
    let make_slot () =
      let entries = ref [] in
      let build chunk =
        let n = List.length chunk in
        let index = Hashtbl.create n in
        List.iteri (fun i k -> Hashtbl.replace index k i) chunk;
        let matched =
          List.filter (fun (k, _) -> Hashtbl.mem index k) (List.rev !entries)
        in
        match matched with
        | [] -> None
        | _ ->
            let ids = List.map S.Id.of_string chunk in
            let q =
              S.Selection.map
                (fun results () ->
                  if List.length results <> n then
                    let e =
                      `Decode
                        ( [],
                          Printf.sprintf "nodes: %d values for %d IDs"
                            (List.length results) n )
                    in
                    List.iter (fun (_, give) -> give (Error e)) matched
                  else
                    let arr = Array.of_list results in
                    List.iter
                      (fun (k, give) ->
                        match Hashtbl.find_opt index k with
                        | Some i ->
                            give
                              (Result.map_error
                                 (fun e -> (e :> failure))
                                 arr.(i))
                        | None ->
                            give
                              (Error
                                 (`Decode ([], "nodes: an ID without a value"))))
                      matched)
                (nodes ids)
            in
            let fail e = List.iter (fun (_, give) -> give (Error e)) matched in
            Some (q, fail)
      in
      (Tag.Slot entries, build)
    in
    fun (id : k S.Id.t) () ->
      let cell = ref None in
      let k = S.Id.to_string id in
      let give r = cell := Some r in
      let register (s : slots) =
        match Hashtbl.find_opt s.table lid with
        | Some (Tag.Slot r, _) -> r := (k, give) :: !r
        | Some _ -> assert false
        | None ->
            let tag, build = make_slot () in
            (match tag with
            | Tag.Slot r -> r := [ (k, give) ]
            | _ -> assert false);
            Hashtbl.add s.table lid (tag, build);
            s.order <- lid :: s.order
      in
      Blocked
        ([ Node { key; id = k; register; estimate } ], fun () -> await cell)

  let check_max_pages fn = function
    | Some m when m < 1 -> invalid_arg (fn ^ ": max_pages < 1")
    | _ -> ()

  let drain ?max_pages (p : _ S.Page.t) =
    check_max_pages "Graphql_select_openapi.Fetch.drain" max_pages;
    fun () ->
      let rec go n acc (p : _ S.Page.t) =
        let acc = List.rev_append p.items acc in
        match (p.next, max_pages) with
        | None, _ -> Done (List.rev acc)
        | Some _, Some m when n >= m -> Failed (`Page_limit m)
        | Some q, _ -> bind_step (fetch q ()) (go (n + 1) acc)
      in
      go 1 [] p

  module Syntax = struct
    let ( let* ) = bind
    let ( and* ) = both
  end

  let ( let* ) = bind
  let ( and* ) = both
end

module Make (Runner : R.RUNNER) = struct
  module String_set = Set.Make (String)

  let ( let* ) = Runner.Io.bind

  let rec iter_s f = function
    | [] -> Runner.Io.return ()
    | x :: xs ->
        let* () = f x in
        iter_s f xs

  let split_at n l =
    let rec go n acc = function
      | x :: rest when n > 0 -> go (n - 1) (x :: acc) rest
      | rest -> (List.rev acc, rest)
    in
    go n [] l

  module Client = struct
    type t = {
      runner : Runner.client;
      path : string option;
      compact : bool;
      batch : int;
      ids : int;
      cost : S.Cost.t option;
      on_budget : (Budget.t -> unit) option;
    }

    let check ~batch ~ids =
      if batch < 1 then
        invalid_arg "Graphql_select_openapi.Make.Client: batch < 1";
      if ids < 1 then invalid_arg "Graphql_select_openapi.Make.Client: ids < 1"

    let make ?path ?(compact = false) ?(batch = 10) ?(ids = 100) ?cost
        ?on_budget runner =
      check ~batch ~ids;
      { runner; path; compact; batch; ids; cost; on_budget }

    let with_ ?path ?compact ?batch ?ids ?cost ?on_budget c =
      let pick o d = match o with Some v -> v | None -> d in
      let c =
        {
          c with
          path = (match path with Some _ -> path | None -> c.path);
          compact = pick compact c.compact;
          batch = pick batch c.batch;
          ids = pick ids c.ids;
          cost = (match cost with Some _ -> cost | None -> c.cost);
          on_budget =
            (match on_budget with Some _ -> on_budget | None -> c.on_budget);
        }
      in
      check ~batch:c.batch ~ids:c.ids;
      c

    let with_cost c cost = { c with cost }
    let with_on_budget c on_budget = { c with on_budget }
    let runner c = c.runner
  end

  let run (c : Client.t) op = Runner.Io.map result (Runner.run c.runner op)

  (* The client's [on_budget], on the budget that a reply's extensions
     report. *)
  let on_extensions (c : Client.t) =
    Option.map (fun f e -> Option.iter f (Budget.of_extensions e)) c.on_budget

  let query_op (c : Client.t) ?operation_name q =
    selection_op ?on_extensions:(on_extensions c) ~prepare:S.Query.prepare
      ~mutation:false ?path:c.path ~compact:c.compact ?operation_name q

  let query c ?operation_name q = run c (query_op c ?operation_name q)

  let mutation (c : Client.t) ?operation_name m =
    run c
      (selection_op ?on_extensions:(on_extensions c) ~prepare:S.Mutation.prepare
         ~mutation:true ?path:c.path ~compact:c.compact ?operation_name m)

  let initial_seen = function
    | Some c -> String_set.singleton c
    | None -> String_set.empty

  let fold_pages_until c ?operation_name ?after page_query f acc =
    let rec page after seen acc =
      let* r = run c (query_op c ?operation_name (page_query after)) in
      match r with
      | Error e -> Runner.Io.return (Error e)
      | Ok (items, (info : S.Connection.page_info)) -> (
          let* step = f acc items in
          match (step, info) with
          | `Stop acc, _ -> Runner.Io.return (Ok acc)
          | `Continue acc, { has_next_page = true; end_cursor = Some cursor }
            when not (String_set.mem cursor seen) ->
              page (Some cursor) (String_set.add cursor seen) acc
          | `Continue acc, _ -> Runner.Io.return (Ok acc))
    in
    page after (initial_seen after) acc

  let continue f acc items = Runner.Io.map (fun a -> `Continue a) (f acc items)

  module Document = struct
    let fold_connection_until (c : Client.t) ?operation_name ?(variables = [])
        ?(cursor = "after") ~query data ~connection f acc =
      let rec page after seen acc =
        let variables =
          List.filter (fun (k, _) -> k <> cursor) variables
          @
          match after with
          | Some c -> [ (cursor, Jsont.Json.string c) ]
          | None -> []
        in
        let* r =
          Runner.run c.runner
            (Document.op_with ?on_extensions:(on_extensions c) ?path:c.path
               ?operation_name ~variables ~query data)
        in
        match r with
        | Error e -> Runner.Io.return (Error (Failure.of_error e))
        | Ok { Response.errors = _ :: _ as errors; _ } ->
            Runner.Io.return (Error (`Field ([], errors)))
        | Ok { data = None; errors = []; _ } -> Runner.Io.return (Ok acc)
        | Ok { data = Some d; errors = []; _ } -> (
            let items, (info : S.Connection.page_info) = connection d in
            let* step = f acc items in
            match (step, info) with
            | `Stop acc, _ -> Runner.Io.return (Ok acc)
            | `Continue acc, { has_next_page = true; end_cursor = Some cursor }
              when not (String_set.mem cursor seen) ->
                page (Some cursor) (String_set.add cursor seen) acc
            | `Continue acc, _ -> Runner.Io.return (Ok acc))
      in
      let first =
        List.find_map
          (fun (k, v) ->
            if k = cursor then
              Jsont.Json.decode Jsont.string v |> Result.to_option
            else None)
          variables
      in
      page first (initial_seen first) acc

    let fold_connection c ?operation_name ?variables ?cursor ~query data
        ~connection f acc =
      fold_connection_until c ?operation_name ?variables ?cursor ~query data
        ~connection (continue f) acc
  end

  let fold_pages c ?operation_name ?after page_query f acc =
    fold_pages_until c ?operation_name ?after page_query (continue f) acc

  let fold_next_until c ?operation_name (p : _ S.Page.t) f acc =
    let rec go (p : _ S.Page.t) acc =
      let* step = f acc p.items in
      match (step, p.next) with
      | `Stop acc, _ | `Continue acc, None -> Runner.Io.return (Ok acc)
      | `Continue acc, Some q -> (
          let* r = query c ?operation_name q in
          match r with
          | Error e -> Runner.Io.return (Error e)
          | Ok p -> go p acc)
    in
    go p acc

  let fold_next c ?operation_name p f acc =
    fold_next_until c ?operation_name p (continue f) acc

  let drain c ?operation_name ?max_pages (p : _ S.Page.t) =
    Fetch.check_max_pages "Graphql_select_openapi.Make.drain" max_pages;
    let rec go n acc (p : _ S.Page.t) =
      let acc = List.rev_append p.items acc in
      match (p.next, max_pages) with
      | None, _ -> Runner.Io.return (Ok (List.rev acc))
      | Some _, Some m when n >= m -> Runner.Io.return (Error (`Page_limit m))
      | Some q, _ -> (
          let* r = query c ?operation_name q in
          match r with
          | Error e -> Runner.Io.return (Error e)
          | Ok p -> go (n + 1) acc p)
    in
    go 1 [] p

  (* A failure of a whole batch that one of its queries may cause, and that
     the batch's halves may not: a document that the server rejects, for
     example because it costs too much, errors that no query owns, and a
     gateway's timeout. *)
  let split_on : failure -> bool = function
    | `Rejected _ | `Field ([], _) -> true
    | `Failed (Unexpected { status = 502 | 504; _ }) -> true
    | _ -> false

  (* A query of a batch. It decodes to what is to be done with its value,
     which is done only once its request has succeeded, since a request
     that is split again was decoded already; [failed] gets its failure;
     [halves], if it has them, are two queries that do its work between
     them, such as a lookup's with half its IDs each. *)
  type item = {
    q : (unit -> unit) S.Query.t;
    failed : failure -> unit;
    halves : (unit -> item * item) option;
  }

  (* Sends queries in batches: those of each set of directives of the
     operation apart, [batch] to a request, and a request that fails as a
     whole, when one of its queries may be the cause, split in two and sent
     again, down to the halves of a single query that has them. *)
  let send_batches (c : Client.t) ?operation_name ~batch (items : item list) =
    let cost = c.cost in
    let rec send group =
      let* r =
        run c
          (selection_op ?on_extensions:(on_extensions c)
             ~prepare:S.Query.prepare_batch ~mutation:false ?path:c.path
             ~compact:c.compact ?operation_name
             (List.map (fun i -> i.q) group))
      in
      match (r, group) with
      | Ok results, _ ->
          List.iter2
            (fun i -> function
              | Ok commit -> commit () | Error e -> i.failed (e :> failure))
            group results;
          Runner.Io.return ()
      | Error e, _ :: _ :: _ when split_on e ->
          let a, b = split_at (List.length group / 2) group in
          let* () = send a in
          send b
      | Error e, [ { halves = Some halves; _ } ] when split_on e ->
          let a, b = halves () in
          let* () = send [ a ] in
          send [ b ]
      | Error e, _ ->
          List.iter (fun i -> i.failed e) group;
          Runner.Io.return ()
    in
    (* Up to [batch] queries to a request, and with a rule, as many as its
       limit allows, by their estimates: one at least. *)
    let estimate, limit =
      match cost with
      | None -> ((fun _ -> 0), max_int)
      | Some c -> ((fun (i : item) -> S.Cost.estimate c i.q), S.Cost.limit c)
    in
    let rec chunks = function
      | [] -> Runner.Io.return ()
      | l ->
          let rec take n total acc = function
            | (i, c) :: rest
              when n < batch && (n = 0 || (total <= limit && c <= limit - total))
              ->
                take (n + 1) (total + c) (i :: acc) rest
            | rest -> (List.rev acc, rest)
          in
          let group, rest = take 0 0 [] l in
          let* () = send group in
          chunks rest
    in
    let chunks l = chunks (List.map (fun i -> (i, estimate i)) l) in
    (* A request for the queries of each set of directives of the
       operation: those of a country's prices apart from the others. *)
    let keyed =
      List.map (fun item -> (S.Query.directives_key item.q, item)) items
    in
    let keys = List.sort_uniq compare (List.map fst keyed) in
    iter_s
      (fun k ->
        chunks
          (List.filter_map
             (fun (k', item) -> if k' = k then Some item else None)
             keyed))
      keys

  (* Fetch.t: a round at a time. The lookups of a round are grouped by
     their document and variables, IDs aside; each group asks for its
     distinct IDs, [ids] to a [nodes] field, and its lookups, given the
     same IDs, merge into that field, each decoding it with its own
     selection. *)
  (* [batch] queries to a request: [lookup] sends a chunk to a request. *)
  let fetch_with ~batch (c : Client.t) ?operation_name t =
    let ids = c.ids and cost = c.cost in
    let round requests =
      let queries =
        List.filter_map
          (function
            | Fetch.Query (q, give) ->
                Some
                  {
                    q = S.Selection.map (fun v () -> give (Ok v)) q;
                    failed = (fun e -> give (Error e));
                    halves = None;
                  }
            | Fetch.Node _ -> None)
          requests
      in
      (* The lookups, by group, in the order of their first. *)
      let groups = Hashtbl.create 8 and order = ref [] in
      List.iter
        (function
          | Fetch.Node { key; _ } as r ->
              if not (Hashtbl.mem groups key) then order := key :: !order;
              Hashtbl.replace groups key
                (r :: Option.value ~default:[] (Hashtbl.find_opt groups key))
          | Fetch.Query _ -> ())
        requests;
      let rec chunks = function
        | [] -> []
        | l ->
            let c, rest = split_at ids l in
            c :: chunks rest
      in
      let lookups =
        List.concat_map
          (fun key ->
            let members = List.rev (Hashtbl.find groups key) in
            let seen = Hashtbl.create 64 in
            let slots : Fetch.slots =
              { table = Hashtbl.create 4; order = [] }
            in
            let estimate =
              match members with
              | Fetch.Node { estimate; _ } :: _ -> estimate
              | _ -> assert false
            in
            let distinct =
              List.filter_map
                (function
                  | Fetch.Node { id; register; _ } ->
                      register slots;
                      if Hashtbl.mem seen id then None
                      else (
                        Hashtbl.add seen id ();
                        Some id)
                  | Fetch.Query _ -> assert false)
                members
            in
            let builds =
              List.rev_map
                (fun lid -> snd (Hashtbl.find slots.table lid))
                slots.order
            in
            (* The query of the lookups of [chunk], which a rejected
               request splits into the queries of its halves. *)
            let rec item chunk =
              let built = List.filter_map (fun build -> build chunk) builds in
              let n = List.length chunk in
              {
                q =
                  S.Selection.map
                    (fun commits () -> List.iter (fun c -> c ()) commits)
                    (S.Selection.list (List.map fst built));
                failed = (fun e -> List.iter (fun (_, fail) -> fail e) built);
                halves =
                  (if n < 2 then None
                   else
                     Some
                       (fun () ->
                         let a, b = split_at (n / 2) chunk in
                         (item a, item b)));
              }
            in
            (* A chunk whose lookups would cost more than the rule's limit,
               in halves, as long as a half costs less than the whole: by
               some rules, the IDs of a lookup cost nothing. *)
            let rec fit chunk =
              match cost with
              | Some c when List.length chunk > 1 ->
                  let e = estimate chunk c and n = List.length chunk in
                  let first, second = split_at (n / 2) chunk in
                  if e > S.Cost.limit c && estimate first c < e then
                    fit first @ fit second
                  else [ item chunk ]
              | _ -> [ item chunk ]
            in
            List.concat_map fit (chunks distinct))
          (List.rev !order)
      in
      send_batches c ?operation_name ~batch (queries @ lookups)
    in
    let rec go = function
      | Fetch.Done v -> Runner.Io.return (Ok v)
      | Fetch.Failed e -> Runner.Io.return (Error e)
      | Fetch.Blocked (requests, k) ->
          let* () = round requests in
          go (k ())
    in
    go (t ())

  (* The next pages of all, a round at a time: each in a catch, so that
     its failure is its own. *)
  let fetch (c : Client.t) = fetch_with ~batch:c.batch c

  let drain_all c ?operation_name ?max_pages pages =
    Fetch.check_max_pages "Graphql_select_openapi.Make.drain_all" max_pages;
    let* r =
      fetch c ?operation_name
        (Fetch.map_p (fun p -> Fetch.catch (Fetch.drain ?max_pages p)) pages)
    in
    match r with
    | Ok l -> Runner.Io.return l
    | Error _ -> assert false (* Each fetch is caught. *)

  (* A lookup alone: its chunks one to a request. *)
  let lookup c ?operation_name nodes id_list =
    let get = Fetch.fetch_node nodes in
    let* r =
      fetch_with ~batch:1 c ?operation_name
        (Fetch.map_p (fun id -> Fetch.catch (get id)) id_list)
    in
    match r with
    | Ok l -> Runner.Io.return l
    | Error _ -> assert false (* Each fetch is caught. *)
end
