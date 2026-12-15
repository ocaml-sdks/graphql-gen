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
   that the API's rules classify it: a rate limit, say). *)
let reply_jsont data =
  Jsont.map ~kind:"GraphQL response"
    ~dec:(fun (r : _ Response.reply) ->
      match r with
      | { data = None; errors = _ :: _ as errors } ->
          Jsont.Error.msg Jsont.Meta.none ("GraphQL errors: " ^ summary errors)
      | { data = None; errors = [] } ->
          Jsont.Error.msg Jsont.Meta.none
            "GraphQL response without data or errors"
      | r -> r)
    ~enc:Fun.id
    (Response.reply_jsont data)

let var codec v =
  match Jsont.Json.encode' codec v with
  | Ok j -> j
  | Error e ->
      invalid_arg ("Graphql_select_openapi.var: " ^ Openapi_runtime.json_error e)

let op ?base_url ?(path = "/graphql") ?operation_name ?(variables = [])
    ?idempotent ?mutation ~query data =
  (* A mutation is not sent again after a failure that may have been
     performed; a query is (a 502 or 504: GitHub's timeouts). Pacing
     spaces mutations only: a query, though a POST, is a read. *)
  let mutation =
    match mutation with Some b -> b | None -> S.Request.is_mutation query
  in
  let idempotent = match idempotent with Some b -> b | None -> not mutation in
  R.make ~meth:`POST ?base_url ~path ~idempotent ~mutation
    ~body:
      (R.Json_body
         (Jsont.json, S.Request.to_json { query; variables; operation_name }))
    ~response:(R.Json (reply_jsont data))
    ()

let data (r : _ Response.reply) =
  match r with
  | { data = Some d; errors = [] } -> Ok d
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

let rate_limit_codes = R.Retry.graphql_rate_limit_codes
let classify = R.Retry.graphql_rate_limits

(* Selections. *)

type failure = [ S.Error.t | `Failed of R.error ]

(* A server error, such as GitHub's 502 after a 10 s timeout, or an
   authentication/authorization error (401/403), is a failed request even
   when its body has GraphQL errors: only 2xx and 400 responses are GraphQL
   rejections. *)
let failure (e : R.error) : failure =
  match e with
  | Unexpected { status; _ }
    when (status >= 200 && status < 300) || status = 400 -> (
      match errors e with [] -> `Failed e | l -> `Rejected l)
  | _ -> `Failed e

let failure_errors : failure -> _ = function
  | `Failed e -> errors e
  | #S.Error.t as e -> S.Error.errors e

let pp_failure ppf : failure -> unit = function
  | `Failed e -> Format.fprintf ppf "request failed: %a" R.pp_error e
  | #S.Error.t as e -> S.Error.pp ppf e

let selection_op ~prepare ~mutation ?base_url ?path ?compact ?operation_name sel
    =
  let (r : S.Request.t), decode = prepare ?compact ?operation_name sel in
  let o =
    op ?base_url ?path ?operation_name ~variables:r.variables
      ~idempotent:(not mutation) ~mutation ~query:r.query Jsont.json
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
  | Error e -> Error (failure e)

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

  let drain (p : _ S.Page.t) () =
    let rec go acc (p : _ S.Page.t) =
      let acc = List.rev_append p.items acc in
      match p.next with
      | None -> Done (List.rev acc)
      | Some q -> bind_step (fetch q ()) (go acc)
    in
    go [] p

  module Syntax = struct
    let ( let* ) = bind
    let ( and* ) = both
  end

  let ( let* ) = bind
  let ( and* ) = both
end

module Make (Runner : R.RUNNER) = struct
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

  let run client op = Runner.Io.map result (Runner.run client op)

  let query client ?base_url ?path ?compact ?operation_name q =
    run client (Query.op ?base_url ?path ?compact ?operation_name q)

  let mutation client ?base_url ?path ?compact ?operation_name m =
    run client (Mutation.op ?base_url ?path ?compact ?operation_name m)

  let fold_connection client ?base_url ?path ?operation_name ?(variables = [])
      ?(cursor = "after") ~query data ~connection f acc =
    let rec page after acc =
      let variables =
        List.filter (fun (k, _) -> k <> cursor) variables
        @
        match after with
        | Some c -> [ (cursor, Jsont.Json.string c) ]
        | None -> []
      in
      let* r =
        Runner.run client
          (op ?base_url ?path ?operation_name ~variables ~query data)
      in
      match r with
      | Error e -> Runner.Io.return (Error (`Request e))
      | Ok { Response.errors = _ :: _ as errors; _ } ->
          Runner.Io.return (Error (`Graphql errors))
      | Ok { data = None; errors = [] } -> Runner.Io.return (Ok acc)
      | Ok { data = Some d; errors = [] } -> (
          let items, (info : S.Connection.page_info) = connection d in
          let* acc = f acc items in
          match info with
          | { has_next_page = true; end_cursor = Some c } when Some c <> after
            ->
              page (Some c) acc
          | _ -> Runner.Io.return (Ok acc))
    in
    page
      (List.find_map
         (fun (k, v) ->
           if k = cursor then
             Jsont.Json.decode Jsont.string v |> Result.to_option
           else None)
         variables)
      acc

  let fold_pages client ?base_url ?path ?compact ?operation_name ?after
      page_query f acc =
    let rec page after acc =
      let* r =
        run client
          (Query.op ?base_url ?path ?compact ?operation_name (page_query after))
      in
      match r with
      | Error e -> Runner.Io.return (Error e)
      | Ok (items, (info : S.Connection.page_info)) -> (
          let* acc = f acc items in
          match info with
          | { has_next_page = true; end_cursor = Some c } when Some c <> after
            ->
              page (Some c) acc
          | _ -> Runner.Io.return (Ok acc))
    in
    page after acc

  let fold_next client ?base_url ?path ?compact ?operation_name (p : _ S.Page.t)
      f acc =
    let rec go (p : _ S.Page.t) acc =
      let* acc = f acc p.items in
      match p.next with
      | None -> Runner.Io.return (Ok acc)
      | Some q -> (
          let* r = query client ?base_url ?path ?compact ?operation_name q in
          match r with
          | Error e -> Runner.Io.return (Error e)
          | Ok p -> go p acc)
    in
    go p acc

  let drain client ?base_url ?path ?compact ?operation_name p =
    let* r =
      fold_next client ?base_url ?path ?compact ?operation_name p
        (fun acc l -> Runner.Io.return (List.rev_append l acc))
        []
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
  let send_batches client ?base_url ?path ?compact ?operation_name ?cost ~batch
      (items : item list) =
    let rec send group =
      let* r =
        run client
          (Query.batch_op ?base_url ?path ?compact ?operation_name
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

  let drain_all client ?base_url ?path ?compact ?operation_name ?(batch = 10)
      ?cost (pages : _ S.Page.t list) =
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
    let rec rounds () =
      match List.filter (fun i -> next.(i) <> None) (List.init n Fun.id) with
      | [] ->
          Runner.Io.return
            (List.init n (fun i ->
                 match failed.(i) with
                 | Some e -> Error e
                 | None -> Ok (List.concat (List.rev got.(i)))))
      | pending ->
          let item i =
            {
              q =
                S.Selection.map
                  (fun (p : _ S.Page.t) () ->
                    got.(i) <- p.items :: got.(i);
                    next.(i) <- p.next)
                  (Option.get next.(i));
              failed = fail i;
              halves = None;
            }
          in
          let* () =
            send_batches client ?base_url ?path ?compact ?operation_name ?cost
              ~batch (List.map item pending)
          in
          rounds ()
    in
    rounds ()

  (* Fetch.t: a round at a time. The lookups of a round are grouped by
     their document and variables, IDs aside; each group asks for its
     distinct IDs, [ids] to a [nodes] field, and its lookups, given the
     same IDs, merge into that field, each decoding it with its own
     selection. *)
  let fetch client ?base_url ?path ?compact ?operation_name ?(batch = 10)
      ?(ids = 100) ?cost t =
    if batch < 1 then invalid_arg "Graphql_select_openapi.fetch: batch < 1";
    if ids < 1 then invalid_arg "Graphql_select_openapi.fetch: ids < 1";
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
      send_batches client ?base_url ?path ?compact ?operation_name ?cost ~batch
        (queries @ lookups)
    in
    let rec go = function
      | Fetch.Done v -> Runner.Io.return (Ok v)
      | Fetch.Failed e -> Runner.Io.return (Error e)
      | Fetch.Blocked (requests, k) ->
          let* () = round requests in
          go (k ())
    in
    go (t ())

  let lookup client ?base_url ?path ?compact ?operation_name ?(batch = 100)
      ?cost nodes ids =
    if batch < 1 then invalid_arg "Graphql_select_openapi.lookup: batch < 1";
    (* Each ID once, in the order of its first occurrence. *)
    let seen = Hashtbl.create 64 in
    let distinct =
      List.filter
        (fun id ->
          let k = S.Id.to_string id in
          (not (Hashtbl.mem seen k))
          &&
          (Hashtbl.add seen k ();
           true))
        ids
    in
    let results = Hashtbl.create 64 in
    let set id r = Hashtbl.replace results (S.Id.to_string id) r in
    let rec send chunk =
      let* r =
        query client ?base_url ?path ?compact ?operation_name (nodes chunk)
      in
      match r with
      | Ok l when List.length l = List.length chunk ->
          List.iter2
            (fun id r -> set id (Result.map_error (fun e -> (e :> failure)) r))
            chunk l;
          Runner.Io.return ()
      | Ok l ->
          let e =
            `Decode
              ( [],
                Printf.sprintf "nodes: %d values for %d IDs" (List.length l)
                  (List.length chunk) )
          in
          List.iter (fun id -> set id (Error e)) chunk;
          Runner.Io.return ()
      | Error e when List.length chunk > 1 && split_on e ->
          let a, b = split_at (List.length chunk / 2) chunk in
          let* () = send a in
          send b
      | Error e ->
          List.iter (fun id -> set id (Error e)) chunk;
          Runner.Io.return ()
    in
    (* A chunk that would cost more than the rule's limit, in halves, as
       long as a half costs less than the whole. *)
    let rec fit chunk =
      match cost with
      | Some c when List.length chunk > 1 ->
          let e = S.Cost.estimate c (nodes chunk) and n = List.length chunk in
          let first, second = split_at (n / 2) chunk in
          if e > S.Cost.limit c && S.Cost.estimate c (nodes first) < e then
            fit first @ fit second
          else [ chunk ]
      | _ -> [ chunk ]
    in
    let rec chunks = function
      | [] ->
          Runner.Io.return
            (List.map (fun id -> Hashtbl.find results (S.Id.to_string id)) ids)
      | l ->
          let head, rest = split_at batch l in
          let* () = iter_s send (fit head) in
          chunks rest
    in
    chunks distinct
end
