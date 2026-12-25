(* Graphql_select without a network, with the GitHub modules
   of ./github: printed documents (merging, aliases, variables, type
   conditions, empty selections, mutations), and canned responses decoded
   through the operations (partial data, errors routed by path, requests
   without data, nulls, unknown enum values and union members). *)
module R = struct
  include Openapi_runtime
  include Openapi_runner
end

module S = Graphql_select
module O = Graphql_select_openapi
open Github_graphql
open Selection

let json j = Result.get_ok (Jsont_bytesrw.encode_string Jsont.json j)

let print_request title (r : S.Request.t) =
  Printf.printf "== %s\n%s" title r.query;
  if not (String.ends_with ~suffix:"\n" r.query) then print_newline ();
  List.iter (fun (v, j) -> Printf.printf "  $%s = %s\n" v (json j)) r.variables

let query title q = print_request title (Query.request q)
let mutation title q = print_request title (Mutation.request q)

(* Printing. *)

type issue = { number : int; title : string; labels : string list }

let issue =
  let+ number = Issue.number
  and+ title = Issue.title
  and+ labels = Issue.labels ~first:10 (Connection.nodes Label.name) in
  { number; title; labels = Option.value labels ~default:[] }

let dune_issues ?after () =
  Query.repository ~owner:"ocaml" ~name:"dune"
    (Repository.issues ~first:2 ?after ~states:[ `OPEN ]
       (let+ nodes = Connection.nodes issue and+ page = Connection.page_info in
        (nodes, page)))

let () =
  query "nested: a connection, its nodes and pageInfo" (dune_issues ());
  query "with a cursor" (dune_issues ~after:"Y3Vyc29yOjI=" ());
  Printf.printf
    "== the document depends only on the shape: other cursor, same document: %b\n"
    ((Query.request (dune_issues ~after:"Y3Vyc29yOjI=" ())).query
   = (Query.request (dune_issues ~after:"Y3Vyc29yOjQ=" ())).query);
  query "merging: equal arguments merge, recursively"
    (Query.repository ~owner:"ocaml" ~name:"dune"
       (let+ _ = Repository.name
        and+ _ = Repository.issues ~first:10 (Connection.nodes Issue.number)
        and+ _ = Repository.name
        and+ _ = Repository.issues ~first:10 (Connection.nodes Issue.title)
        and+ _ = Repository.issues ~first:5 (Connection.nodes Issue.title)
        and+ _ = Repository.issues ~first:10 (Connection.nodes Issue.url) in
        ()));
  query "two repositories at the root (and+): one request, aliased"
    (let+ a =
       Query.repository ~owner:"ocaml" ~name:"dune" Repository.stargazer_count
     and+ b =
       Query.repository ~owner:"ocaml" ~name:"opam" Repository.stargazer_count
     and+ c =
       Query.repository ~owner:"ocaml" ~name:"dune" Repository.name_with_owner
     in
     (a, b, c));
  query "a union: state differs in type, title does not"
    (Query.repository ~owner:"ocaml" ~name:"dune"
       (Repository.issue_or_pull_request ~number:1
          (Issue_or_pull_request.cases
             ~issue:
               (let+ s = Issue.state and+ t = Issue.title in
                (Issue_state.to_string s, t))
             ~pull_request:
               (let+ s = Pull_request.state
                and+ t = Pull_request.title
                and+ m = Pull_request.merged in
                ( (Pull_request_state.to_string s
                  ^ if m then " (merged)" else ""),
                  t ))
             ~other:(fun t -> (t, "?"))
             ())));
  query "an interface: node(id:), on_<type>"
    (Query.node ~id:(Id.of_string "I_kwDOAB")
       (let+ id = Node.id
        and+ i =
          Node.on_issue
            (let+ n = Issue.number and+ a = Issue.author Actor.login in
             (n, a))
        and+ p = Node.on_pull_request Pull_request.number
        and+ u = Node.on_user (Selection.map Option.some User.login) in
        (id, i, p, u)));
  query "a field with a sub-selection in two fragments: two response keys"
    (Query.node ~id:(Id.of_string "I_kwDOAB")
       (let+ i = Node.on_issue (Issue.author Actor.login)
        and+ p = Node.on_pull_request (Pull_request.author Actor.url) in
        (i, p)));
  query "empty selections"
    (let+ () = Query.viewer (pure ()) and+ () = pure () in
     ());
  query "nothing at all" (pure ());
  query "an input object, a date, an enum list"
    (Query.repository ~owner:"ocaml" ~name:"dune"
       (Repository.issues ~last:3 ~labels:[ "bug" ]
          ~states:[ `OPEN; `Unknown "LOCKED" ]
          ~order_by:(Issue_order.make ~direction:`DESC ~field:`CREATED_AT ())
          (Connection.nodes Issue.created_at)));
  query "a required root, rate limit"
    (let+ v = Query.viewer User.login
     and+ r = Selection.required (Query.rate_limit Rate_limit.cost) in
     (v, r));
  print_request "an operation name"
    (Query.request ~operation_name:"Viewer" (Query.viewer User.login));
  print_request "compact: a union, aliases, an interface"
    (Query.request ~compact:true ~operation_name:"Compact"
       (let+ a =
          Query.repository ~owner:"ocaml" ~name:"dune"
            (Repository.issue_or_pull_request ~number:1
               (Issue_or_pull_request.cases
                  ~issue:
                    (let+ _ = Issue.state and+ _ = Issue.title in
                     ())
                  ~pull_request:
                    (let+ _ = Pull_request.state and+ _ = Pull_request.title in
                     ())
                  ~other:ignore ()))
        and+ b =
          Query.node ~id:(Id.of_string "I_1")
            (Node.on_issue (Issue.author Actor.login))
        and+ c = Query.viewer (pure ()) in
        (a, b, c)));
  let star id =
    Mutation.add_star
      ~input:(Add_star_input.make ~starrable_id:(Id.of_string id) ())
      Add_star_payload.client_mutation_id
  in
  mutation "mutations are never merged"
    (let+ a = star "R_1" and+ b = star "R_1" and+ c = star "R_2" in
     (a, b, c));
  print_request "compact: a mutation"
    (Mutation.request ~compact:true
       (let+ a = star "R_1" and+ b = star "R_2" in
        (a, b)));
  print_request "compact: no variables"
    (Query.request ~compact:true
       (Query.viewer
          (let+ a = User.login and+ () = pure () in
           a)));
  mutation "an explicit null"
    (Mutation.add_star
       ~input:
         (Add_star_input.make ~starrable_id:(Id.of_string "R_1")
            ~client_mutation_id:"x" ()
         |> Add_star_input.clear_client_mutation_id)
       (Add_star_payload.starrable Starrable.viewer_has_starred));
  let op = O.Query.op (Query.viewer User.login)
  and m = O.Mutation.op (star "R_1") in
  let http =
    R.to_http ~base_url:"https://api.github.com" ~auth:(R.Token "t") op
  in
  Printf.printf
    "== operations\n\
    \  query: %s %s, idempotent %b, mutation %b\n\
    \  mutation: idempotent %b, mutation %b\n\
    \  body: %s\n"
    http.meth http.url
    (op.idempotent = Some true)
    (op.mutation = Some true) (m.idempotent = Some true)
    (m.mutation = Some true) (Option.get http.body)

(* Decoding: canned responses through the operations, as a runner would
   decode them. *)

let decode ?(status = 200) (op : ('a, S.Error.t) result R.op) body =
  O.result (R.of_http op ~status body)

let show pp title op body =
  Printf.printf "== %s\n" title;
  match decode op body with
  | Ok v -> Format.printf "  ok: %a@." pp v
  | Error e ->
      Format.printf "  error: %a@." O.Failure.pp e;
      let kinds =
        List.map Error_kind.to_string
          (Error_kind.of_errors (O.Failure.errors e))
      in
      if kinds <> [] then
        Printf.printf "  kinds: %s\n" (String.concat ", " kinds)

let pp_list pp =
  Format.pp_print_list ~pp_sep:(fun ppf () -> Format.fprintf ppf ";@ ") pp

let pp_opt pp ppf = function
  | None -> Format.fprintf ppf "None"
  | Some v -> Format.fprintf ppf "Some %a" pp v

let pp_issue ppf i =
  Format.fprintf ppf "#%d %S [%s]" i.number i.title
    (String.concat ", " i.labels)

let pp_page ppf (p : S.Connection.page_info) =
  Format.fprintf ppf "{next %b, cursor %s}" p.has_next_page
    (Option.value p.end_cursor ~default:"-")

let pp_issues =
  pp_opt (fun ppf (l, p) ->
      Format.fprintf ppf "[%a] %a" (pp_list pp_issue) l pp_page p)

let pp_result pp ppf = function
  | Ok v -> pp ppf v
  | Error e -> Format.fprintf ppf "Error (%a)" S.Error.pp e

let issues_op = O.Query.op (dune_issues ())

let issue_json n title labels =
  Printf.sprintf {|{"number":%d,"title":%S,"labels":{"nodes":[%s]}}|} n title
    (String.concat "," (List.map (Printf.sprintf {|{"name":%S}|}) labels))

let () =
  show pp_issues "a connection" issues_op
    (Printf.sprintf
       {|{"data":{"repository":{"issues":{"nodes":[%s,%s],"pageInfo":{"hasNextPage":true,"endCursor":"Y3Vyc29yOjI="}}}}}|}
       (issue_json 12 "A" [ "bug"; "easy" ])
       (issue_json 15 "B" []));
  show pp_issues "a null node, no error: left out" issues_op
    (Printf.sprintf
       {|{"data":{"repository":{"issues":{"nodes":[null,%s],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}|}
       (issue_json 15 "B" []));
  show pp_issues "a null node with an error under it: the error" issues_op
    (Printf.sprintf
       {|{"data":{"repository":{"issues":{"nodes":[null,%s],"pageInfo":{"hasNextPage":false,"endCursor":null}}}},
          "errors":[{"type":"FORBIDDEN","message":"Resource not accessible","path":["repository","issues","nodes",0,"title"]}]}|}
       (issue_json 15 "B" []));
  show pp_issues "a missing repository: not None, but its error" issues_op
    {|{"data":{"repository":null},"errors":[{"type":"NOT_FOUND","path":["repository"],"locations":[{"line":2,"column":3}],"message":"Could not resolve to a Repository with the name 'ocaml/dune'."}]}|};
  show pp_issues "a null repository without error" issues_op
    {|{"data":{"repository":null}}|};
  show pp_issues "a response without data (validation): rejected" issues_op
    {|{"errors":[{"path":["query","repository","stars"],"extensions":{"code":"undefinedField"},"locations":[{"line":3,"column":5}],"message":"Field 'stars' doesn't exist on type 'Repository'"}]}|};
  show pp_issues "the node limit" issues_op
    {|{"data":null,"errors":[{"type":"MAX_NODE_LIMIT_EXCEEDED","message":"This query requests up to 1,000,000 nodes which exceeds the maximum limit of 500,000."}]}|};
  show pp_issues "an error that no null explains" issues_op
    {|{"data":{"repository":{"issues":{"nodes":[],"pageInfo":{"hasNextPage":false,"endCursor":null}}}},"errors":[{"type":"SOMETHING_NEW","message":"?","path":["repository","issues"]}]}|};
  show pp_issues "a value that does not decode" issues_op
    {|{"data":{"repository":{"issues":{"nodes":[{"number":"x","title":"A","labels":null}],"pageInfo":{"hasNextPage":false,"endCursor":null}}}}}|};
  show pp_issues "a missing key" issues_op
    {|{"data":{"repository":{"issues":{"nodes":[{"title":"A","labels":null}]}}}}|};
  print_endline "== an HTTP failure";
  match decode ~status:502 issues_op "" with
  | Error (`Failed e) -> Format.printf "  `Failed (%a)@." R.pp_error e
  | _ -> print_endline "  ?"

(* Error-induced nulls: a non-null field fails, its nullable ancestor is
   null, the error is at the leaf. *)
let () =
  let q =
    Query.repository ~owner:"ocaml" ~name:"dune"
      (Repository.issues ~first:1
         (Connection.nodes
            (let+ n = Issue.number and+ a = Issue.author Actor.login in
             (n, a))))
  in
  let pp =
    pp_opt
      (pp_list (fun ppf (n, a) ->
           Format.fprintf ppf "#%d by %a" n (pp_opt Format.pp_print_string) a))
  in
  show pp "a nullable author: null" (O.Query.op q)
    {|{"data":{"repository":{"issues":{"nodes":[{"number":1,"author":null}]}}}}|};
  show pp "a nullable author, nulled by an error under it" (O.Query.op q)
    {|{"data":{"repository":{"issues":{"nodes":[{"number":1,"author":null}]}}},"errors":[{"message":"boom","path":["repository","issues","nodes",0,"author","login"]}]}|};
  show pp "an error elsewhere: not the author's, unexplained" (O.Query.op q)
    {|{"data":{"repository":{"issues":{"nodes":[{"number":1,"author":{"login":"x"}}]}}},"errors":[{"message":"boom","path":["repository","issues","nodes",1]}]}|}

(* Aliases: each decoder reads its response key; errors by full path. *)
let () =
  let repo name =
    Query.repository ~owner:"ocaml" ~name Repository.stargazer_count
  in
  let pp = pp_opt (fun ppf -> Format.fprintf ppf "%d") in
  let both =
    O.Query.op
      (let+ a = repo "dune" and+ b = repo "nope" in
       (a, b))
  in
  let body =
    {|{"data":{"repository_1":{"stargazerCount":1700},"repository_2":null},"errors":[{"type":"NOT_FOUND","path":["repository_2"],"message":"Could not resolve to a Repository with the name 'ocaml/nope'."}]}|}
  in
  show
    (fun ppf (a, b) -> Format.fprintf ppf "%a, %a" pp a pp b)
    "two repositories, one missing" both body;
  let caught =
    O.Query.op
      (let+ a = Selection.catch (repo "dune")
       and+ b = Selection.catch (repo "nope") in
       (a, b))
  in
  show
    (fun ppf (a, b) ->
      Format.fprintf ppf "%a,@ %a" (pp_result pp) a (pp_result pp) b)
    "the same, each caught" caught body;
  show
    (fun ppf -> Format.fprintf ppf "%d")
    "required, null"
    (O.Query.op (Selection.required (repo "dune")))
    {|{"data":{"repository":null}}|}

(* Type conditions: __typename decides; unknown members and enum values. *)
let () =
  let item =
    Issue_or_pull_request.cases
      ~issue:
        (let+ s = Issue.state and+ t = Issue.title in
         Printf.sprintf "issue %S, %s" t (Issue_state.to_string s))
      ~pull_request:
        (let+ s = Pull_request.state and+ t = Pull_request.title in
         Printf.sprintf "pull request %S, %s" t
           (match s with
           | `MERGED -> "merged"
           | `OPEN | `CLOSED -> "not merged"
           | `Unknown s -> "unknown state " ^ s))
      ~other:(fun t -> "other: " ^ t)
      ()
  in
  let op =
    O.Query.op
      (Query.repository ~owner:"ocaml" ~name:"dune"
         (let+ a = Repository.issue_or_pull_request ~number:1 item
          and+ b = Repository.issue_or_pull_request ~number:2 item
          and+ c = Repository.issue_or_pull_request ~number:3 item
          and+ d = Repository.issue_or_pull_request ~number:4 item in
          [ a; b; c; d ]))
  in
  show
    (pp_opt (pp_list (pp_opt Format.pp_print_string)))
    "a union: cases, other, an unknown enum value" op
    {|{"data":{"repository":{
        "issueOrPullRequest_1":{"__typename":"Issue","state_1":"OPEN","title":"A"},
        "issueOrPullRequest_2":{"__typename":"PullRequest","state_2":"MERGED","title":"B"},
        "issueOrPullRequest_3":{"__typename":"Discussion"},
        "issueOrPullRequest_4":{"__typename":"PullRequest","state_2":"DRAFTED","title":"D"}}}}|};
  let node =
    O.Query.op
      (Query.node ~id:(Id.of_string "I_1")
         (let+ id = Node.id
          and+ i =
            Node.on_issue
              (let+ c = Issue.created_at and+ n = Issue.number in
               (c, n))
          and+ p = Node.on_pull_request Pull_request.number in
          (id, i, p)))
  in
  show
    (pp_opt (fun ppf (id, i, p) ->
         Format.fprintf ppf "%a, issue %a, pull request %a" Id.pp id
           (pp_opt (fun ppf (c, n) ->
                Format.fprintf ppf "#%d of %a" n (Ptime.pp_rfc3339 ()) c))
           i
           (pp_opt (fun ppf -> Format.fprintf ppf "#%d"))
           p))
    "an interface: on_<type>, a date" node
    {|{"data":{"node":{"id":"I_1","__typename":"Issue","createdAt":"2026-12-02T10:15:40+01:00","number":3001}}}|}

(* Lists: nodes(ids:), Selection.list with catch, __typename, and
   Query.decode on a reply. *)
let () =
  let ids = List.map Id.of_string [ "I_1"; "X_2"; "I_3" ] in
  let q =
    Query.nodes ~ids
      (let+ t = Selection.typename and+ n = Node.on_issue Issue.number in
       (t, n))
  in
  query "nodes(ids:)" q;
  let pp =
    pp_list
      (pp_opt (fun ppf (t, n) ->
           Format.fprintf ppf "%s %a" t
             (pp_opt (fun ppf -> Format.fprintf ppf "#%d"))
             n))
  in
  show pp "a null element, no error" (O.Query.op q)
    {|{"data":{"nodes":[{"__typename":"Issue","number":1},null,{"__typename":"PullRequest"}]}}|};
  show pp "a null element, its error" (O.Query.op q)
    {|{"data":{"nodes":[{"__typename":"Issue","number":1},null,{"__typename":"PullRequest"}]},"errors":[{"type":"NOT_FOUND","path":["nodes",1],"message":"Could not resolve to a node with the global id of 'X_2'"}]}|};
  let numbered =
    Query.repository ~owner:"ocaml" ~name:"dune"
      (Selection.list
         (List.map
            (fun n ->
              Selection.catch
                (Repository.issue_or_pull_request ~number:n
                   (Issue_or_pull_request.on_issue Issue.title)))
            [ 1; 2; 3 ]))
  in
  show
    (pp_opt (pp_list (pp_result (pp_opt (pp_opt Format.pp_print_string)))))
    "Selection.list, each caught" (O.Query.op numbered)
    {|{"data":{"repository":{"issueOrPullRequest_1":{"__typename":"Issue","title":"A"},"issueOrPullRequest_2":{"__typename":"PullRequest"},"issueOrPullRequest_3":null}},
       "errors":[{"type":"NOT_FOUND","path":["repository","issueOrPullRequest_3"],"message":"Could not resolve to an issue or pull request with the number of 3."}]}|};
  print_endline "== Query.decode";
  let reply data errors =
    { S.Response.data = Some data; errors; extensions = None }
  in
  let data =
    Jsont_bytesrw.decode_string Jsont.json {|{"viewer":{"login":"octocat"}}|}
    |> Result.get_ok
  in
  (match Query.decode (Query.viewer User.login) (reply data []) with
  | Ok l -> Printf.printf "  ok: %s\n" l
  | Error e -> Format.printf "  error: %a@." S.Error.pp e);
  match
    Query.decode (Query.viewer User.login)
      { S.Response.data = None; errors = []; extensions = None }
  with
  | Ok _ -> print_endline "  ok?"
  | Error e -> Format.printf "  no data: %a@." S.Error.pp e

(* Mutations, and running with a runner. *)
module Fake = struct
  module Io = struct
    type 'a t = 'a

    let return x = x
    let bind x f = f x
    let map f x = f x
    let fail = raise
    let catch f h = try f () with e -> h e
  end

  type client = string

  let run (body : client) op =
    let r = R.to_http ~base_url:"https://x" ~auth:(R.Headers []) op in
    Printf.printf "  sent: %s\n" (Option.get r.body);
    R.of_http op ~status:200 body
end

module Run = O.Make (Fake)

let () =
  print_endline "== a mutation, run";
  let star id =
    Mutation.add_star
      ~input:(Add_star_input.make ~starrable_id:(Id.of_string id) ())
      Add_star_payload.client_mutation_id
  in
  match
    Run.mutation
      (Run.Client.make
         {|{"data":{"addStar_1":{"clientMutationId":null},"addStar_2":{"clientMutationId":"m"}}}|})
      (let+ a = star "R_1" and+ b = star "R_1" in
       (a, b))
  with
  | Ok (a, b) ->
      Printf.printf "  ok: %s, %s\n"
        (Option.value (Option.join a) ~default:"-")
        (Option.value (Option.join b) ~default:"-")
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e

(* The pages of a typed query, run: a runner answering by the [after]
   variable. *)
module Pages = struct
  module Io = Fake.Io

  type client = string option -> string

  let variables =
    Jsont.Object.map Fun.id
    |> Jsont.Object.mem "variables"
         (Jsont.Object.as_string_map Jsont.json)
         ~dec_absent:R.String_map.empty ~enc:Fun.id
    |> Jsont.Object.skip_unknown |> Jsont.Object.finish

  let run (answer : client) op =
    let r = R.to_http ~base_url:"https://x" ~auth:(R.Headers []) op in
    let after =
      match R.decode_json variables (Option.get r.body) with
      | Ok m ->
          Option.bind (R.String_map.find_opt "after" m) (fun j ->
              Result.to_option (Jsont.Json.decode Jsont.string j))
      | Error _ -> None
    in
    Printf.printf "  request: after=%s\n" (Option.value after ~default:"-");
    R.of_http op ~status:200 (answer after)
end

module Run_pages = O.Make (Pages)

let () =
  print_endline "== the pages of a typed query, run";
  let open_issues after =
    Query.repository ~owner:"ocaml" ~name:"dune"
      (Repository.issues ~first:2 ?after ~states:[ `OPEN ]
         (Connection.page issue))
    |> Connection.or_empty
  in
  let page nodes ~next =
    Printf.sprintf
      {|{"data":{"repository":{"issues":{"nodes":[%s],"pageInfo":{"hasNextPage":%b,"endCursor":%s}}}}}|}
      (String.concat ","
         (List.map
            (fun (n, t) ->
              Printf.sprintf {|{"number":%d,"title":%S,"labels":{"nodes":[]}}|}
                n t)
            nodes))
      (next <> None)
      (match next with Some c -> Printf.sprintf "%S" c | None -> "null")
  in
  let answer = function
    | None -> page [ (1, "a"); (2, "b") ] ~next:(Some "Y3Vyc29yOjI=")
    | Some "Y3Vyc29yOjI=" ->
        page [ (3, "c"); (4, "d") ] ~next:(Some "Y3Vyc29yOjQ=")
    | Some "Y3Vyc29yOjQ=" -> page [ (5, "e") ] ~next:None
    | Some _ -> {|{"errors":[{"message":"bad cursor"}]}|}
  in
  let titles acc (l : issue list) = acc @ List.map (fun i -> i.title) l in
  (match
     Run_pages.fold_pages (Run_pages.Client.make answer) open_issues titles []
   with
  | Ok l -> Printf.printf "  titles: %s\n" (String.concat ", " l)
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e);
  print_endline "== from a cursor";
  (match
     Run_pages.fold_pages
       (Run_pages.Client.make answer)
       ~after:"Y3Vyc29yOjI=" open_issues titles []
   with
  | Ok l -> Printf.printf "  titles: %s\n" (String.concat ", " l)
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e);
  print_endline "== no such repository";
  (match
     Run_pages.fold_pages
       (Run_pages.Client.make (fun _ -> {|{"data":{"repository":null}}|}))
       open_issues titles []
   with
  | Ok l -> Printf.printf "  %d titles\n" (List.length l)
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e);
  print_endline "== a failure on the second page";
  let failing = function
    | Some _ -> {|{"errors":[{"message":"Something went wrong"}]}|}
    | None -> answer None
  in
  match
    Run_pages.fold_pages (Run_pages.Client.make failing) open_issues titles []
  with
  | Ok _ -> print_endline "  ok?"
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e

(* fold_pages's example in graphql_select_openapi.mli, compiled. *)
module _ = struct
  [@@@warning "-32"]

  module Runner = Pages
  module Run = Run_pages

  let open_issues after =
    Query.repository ~owner:"ocaml" ~name:"dune"
      (Repository.issues ~first:100 ?after ~states:[ `OPEN ]
         (Connection.page Issue.title))
    |> Connection.or_empty

  let titles client =
    Run.fold_pages (Run.Client.make client) open_issues
      (fun acc l -> Runner.Io.return (acc @ l))
      []
end

(* Pages that carry the query of the next one (Graphql_select.Page), run:
   a runner that prints each request, unless it is quiet, and answers with
   the next of a list of responses. *)
module Script = struct
  module Io = Fake.Io

  type client = { mutable answers : string list; quiet : bool }

  let client ?(quiet = false) answers = { answers; quiet }

  let request =
    Jsont.Object.map (fun q v -> (q, v))
    |> Jsont.Object.mem "query" Jsont.string ~enc:fst
    |> Jsont.Object.mem "variables"
         (Jsont.Object.as_string_map Jsont.json)
         ~dec_absent:R.String_map.empty ~enc:snd
    |> Jsont.Object.skip_unknown |> Jsont.Object.finish

  let run (c : client) op =
    let r = R.to_http ~base_url:"https://x" ~auth:(R.Headers []) op in
    (match R.decode_json request (Option.get r.body) with
    | Ok _ when c.quiet -> print_endline "  (a request)"
    | Ok (query, variables) ->
        print_request "request"
          {
            S.Request.query;
            variables = R.String_map.bindings variables;
            operation_name = None;
          }
    | Error e -> Printf.printf "  not a request: %s\n" e);
    match c.answers with
    | a :: l ->
        c.answers <- l;
        R.of_http op ~status:200 a
    | [] ->
        R.of_http op ~status:200 {|{"errors":[{"message":"no answer left"}]}|}
end

module Run_script = O.Make (Script)

let labels_json names ~next =
  Printf.sprintf {|{"nodes":[%s],"pageInfo":{"hasNextPage":%b,"endCursor":%S}}|}
    (String.concat "," (List.map (Printf.sprintf {|{"name":%S}|}) names))
    (fst next) (snd next)

let issue_page issues ~next =
  Printf.sprintf {|{"nodes":[%s],"pageInfo":{"hasNextPage":%b,"endCursor":%S}}|}
    (String.concat ","
       (List.map
          (fun (n, labels, next) ->
            Printf.sprintf {|{"number":%d,"id":"I_%d","labels":%s}|} n n
              (labels_json labels ~next))
          issues))
    (fst next) (snd next)

(* A repository's issues, two at a time, with the labels of each issue, two
   at a time. *)
let issues =
  Query.repository ~owner:"ocaml" ~name:"dune"
    (let+ id = Repository.id
     and+ issues =
       Repository.issues_paged ~first:2
         (let+ number = Issue.number
          and+ labels = Issue.labels_paged ~first:2 Label.name in
          (number, labels))
     in
     (id, issues))

let first_issues =
  Printf.sprintf {|{"data":{"repository":{"id":"R_1","issues":%s}}}|}
    (issue_page
       [ (1, [ "a"; "b" ], (true, "L2")); (2, [ "c" ], (false, "L1")) ]
       ~next:(true, "C2"))

let () =
  print_endline
    "==== pages under objects: the issues of a repository, and the labels of \
     each";
  let client =
    Script.client
      [
        first_issues;
        Printf.sprintf
          {|{"data":{"node":{"__typename":"Repository","id":"R_1","issues":%s}}}|}
          (issue_page [ (3, [ "d" ], (true, "L1")) ] ~next:(false, "C3"));
        Printf.sprintf
          {|{"data":{"node":{"__typename":"Issue","id":"I_1","labels":%s}}}|}
          (labels_json [ "e" ] ~next:(false, "L3"));
        (* The cursor that it was asked with: the last page. *)
        Printf.sprintf
          {|{"data":{"node":{"__typename":"Issue","id":"I_3","labels":%s}}}|}
          (labels_json [ "f" ] ~next:(true, "L1"));
      ]
  in
  match Run_script.query (Run_script.Client.make client) issues with
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e
  | Ok None -> print_endline "  no repository"
  | Ok (Some (id, issues)) -> (
      Printf.printf "  repository %s\n" (Id.to_string id);
      match Run_script.drain (Run_script.Client.make client) issues with
      | Error e -> Format.printf "  error: %a@." O.Failure.pp e
      | Ok l ->
          List.iter
            (fun (n, labels) ->
              match Run_script.drain (Run_script.Client.make client) labels with
              | Ok names ->
                  Printf.printf "  #%d: %s\n" n (String.concat ", " names)
              | Error e -> Format.printf "  #%d: error: %a@." n O.Failure.pp e)
            l;
          Printf.printf "  %d answers left\n" (List.length client.answers))

(* The next page of a parent that has gone, or that is now something
   else: the pages before it stay with the fold, and the fold fails. *)
let () =
  let vanished title answer =
    Printf.printf "==== %s\n" title;
    let client = Script.client ~quiet:true [ first_issues; answer ] in
    match Run_script.query (Run_script.Client.make client) issues with
    | Error e -> Format.printf "  error: %a@." O.Failure.pp e
    | Ok None -> print_endline "  no repository"
    | Ok (Some (_, issues)) -> (
        let count acc l =
          Printf.printf "  a page of %d issues\n" (List.length l);
          acc + List.length l
        in
        match
          Run_script.fold_next (Run_script.Client.make client) issues count 0
        with
        | Ok n -> Printf.printf "  ok? %d issues\n" n
        | Error e -> Format.printf "  error: %a@." O.Failure.pp e)
  in
  vanished "the parent is null" {|{"data":{"node":null}}|};
  vanished "the parent is null, with an error"
    {|{"data":{"node":null},"errors":[{"type":"NOT_FOUND","path":["node"],"message":"Could not resolve to a node with the global id of 'R_1'"}]}|};
  vanished "the parent is of another type"
    {|{"data":{"node":{"__typename":"Issue"}}}|}

let () =
  print_endline "==== pages under Query";
  let names =
    Query.search_paged ~first:2 ~query:"language:ocaml" ~type_:`REPOSITORY
      (Search_result_item.on_repository Repository.name)
  in
  let client =
    Script.client
      [
        {|{"data":{"search":{"nodes":[{"__typename":"Repository","name":"dune"},{"__typename":"Issue"}],"pageInfo":{"hasNextPage":true,"endCursor":"S2"}}}}|};
        {|{"data":{"search":{"nodes":[{"__typename":"Repository","name":"opam"}],"pageInfo":{"hasNextPage":false,"endCursor":"S3"}}}}|};
      ]
  in
  match Run_script.query (Run_script.Client.make client) names with
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e
  | Ok page -> (
      match Run_script.drain (Run_script.Client.make client) page with
      | Ok l ->
          Printf.printf "  %s\n"
            (String.concat ", "
               (List.map (Option.value ~default:"(not a repository)") l))
      | Error e -> Format.printf "  error: %a@." O.Failure.pp e)

(* The examples of Graphql_select.Page and of drain, in the interfaces,
   compiled. *)
module _ = struct
  [@@@warning "-32"]

  module Run = Run_script

  let issues_and_labels =
    Query.repository ~owner:"ocaml" ~name:"dune"
      (Repository.issues_paged ~first:50
         (let+ title = Issue.title
          and+ labels = Issue.labels_paged ~first:10 Label.name in
          (title, labels)))

  let label_names client (labels : string Graphql_select.Page.t) =
    Run.drain (Run.Client.make client) labels

  module Runner = Script

  let all_labels client (issues : (int * string Graphql_select.Page.t) list) =
    Runner.Io.map
      (List.combine (List.map fst issues))
      (Run.drain_all (Run.Client.make client) (List.map snd issues))

  let some_titles =
    Issue.lookup Issue.title
      [ Id.of_string "I_kwDOAvmw1s5abc"; Id.of_string "I_kwDOAvmw1s5def" ]

  module Fetch = O.Fetch

  let comments = Issue.lookup Issue.title
  let is_bug (_, labels) = List.mem "bug" labels

  let comments_of_bugs client q =
    Run.fetch (Run.Client.make client)
      Fetch.(
        let* issues = fetch q in
        map_p
          (fun (id, _) -> fetch_node comments id)
          (List.filter is_bug issues))

  let titles client ids =
    Run.lookup (Run.Client.make client) (Issue.lookup Issue.title) ids
end

(* Batches (Graphql_select.Query.prepare_batch): queries that do not
   share fields, and errors that go to the query whose root field they are
   under. *)
let repo name =
  Query.repository ~owner:"ocaml" ~name
    (let+ issue = Selection.required (Repository.issue ~number:1 Issue.title)
     and+ pr = Repository.pull_request ~number:1 Pull_request.title in
     (issue, pr))

let () =
  let request, decode =
    S.Query.prepare_batch
      (List.map
         (fun n -> Selection.required (repo n))
         [ "dune"; "dune"; "opam" ])
  in
  print_request "a batch of three queries, two of them the same" request;
  let ok = {|{"issue":{"title":"I"},"pullRequest":{"title":"P"}}|} in
  let show title body =
    Printf.printf "== %s\n" title;
    match
      Jsont_bytesrw.decode_string (S.Response.reply_jsont Jsont.json) body
    with
    | Error e -> Printf.printf "  not a response: %s\n" e
    | Ok reply -> (
        match decode reply with
        | Error e -> Format.printf "  the batch: Error (%a)@." S.Error.pp e
        | Ok l ->
            List.iteri
              (fun i -> function
                | Ok (issue, pr) ->
                    Printf.printf "  query %d: %s, %s\n" i issue
                      (Option.value pr ~default:"no pull request")
                | Error e ->
                    Format.printf "  query %d: Error (%a)@." i S.Error.pp e)
              l)
  in
  show "each its own"
    (Printf.sprintf
       {|{"data":{"repository_1":%s,"repository_2":%s,"repository_3":%s}}|} ok
       ok ok);
  (* The first query fails at its issue, and the error of its pull request,
     which the failure stops it from reading, goes with it: the others
     stand. *)
  show "errors under one query"
    (Printf.sprintf
       {|{"data":{"repository_1":{"issue":null,"pullRequest":null},"repository_2":%s,"repository_3":%s},
          "errors":[{"message":"no issue","path":["repository_1","issue"]},
                    {"message":"no pull request","path":["repository_1","pullRequest"]}]}|}
       ok ok);
  show "an error that a query's value does not explain"
    (Printf.sprintf
       {|{"data":{"repository_1":%s,"repository_2":%s,"repository_3":%s},
          "errors":[{"message":"odd","path":["repository_2","issue","title"]}]}|}
       ok ok ok);
  show "an error of none of them"
    (Printf.sprintf
       {|{"data":{"repository_1":%s,"repository_2":%s,"repository_3":%s},"errors":[{"message":"odd"}]}|}
       ok ok ok);
  show "no data"
    {|{"errors":[{"message":"Query has complexity of 9000, which exceeds max complexity of 1000"}]}|}

(* drain_all: the next pages of many connections, a request per round. *)
let three_issues labels =
  Printf.sprintf {|{"data":{"repository":{"id":"R_1","issues":%s}}}|}
    (issue_page
       (List.mapi (fun i (l, next) -> (i + 1, l, next)) labels)
       ~next:(false, "C1"))

let label_page id names ~next =
  Printf.sprintf {|{"__typename":"Issue","id":%S,"labels":%s}|} id
    (labels_json names ~next)

let drain_all ?quiet ?batch title answers =
  Printf.printf "==== %s\n" title;
  let client = Script.client ?quiet answers in
  match Run_script.query (Run_script.Client.make client) issues with
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e
  | Ok None -> print_endline "  no repository"
  | Ok (Some (_, issues)) ->
      let numbers = List.map fst issues.items in
      let results =
        Run_script.drain_all
          (Run_script.Client.make ?batch client)
          (List.map snd issues.items)
      in
      List.iter2
        (fun n -> function
          | Ok names -> Printf.printf "  #%d: %s\n" n (String.concat ", " names)
          | Error e -> Format.printf "  #%d: error: %a@." n O.Failure.pp e)
        numbers results;
      Printf.printf "  %d answers left\n" (List.length client.answers)

let () =
  drain_all "draining the labels of three issues"
    [
      three_issues
        [
          ([ "a"; "b" ], (true, "L2"));
          ([ "c" ], (true, "M1"));
          ([ "d" ], (false, "N1"));
        ];
      Printf.sprintf {|{"data":{"node_1":%s,"node_2":%s}}|}
        (label_page "I_1" [ "e" ] ~next:(true, "L3"))
        (label_page "I_2" [ "f" ] ~next:(false, "M2"));
      Printf.sprintf {|{"data":{"node":%s}}|}
        (label_page "I_1" [ "g" ] ~next:(false, "L4"));
    ];
  (* Two to a request: the first request is rejected, and its halves are
     sent again, one of which names a parent that has gone. *)
  drain_all ~quiet:true ~batch:2 "a rejected request, split"
    [
      three_issues
        [
          ([ "a" ], (true, "L1"));
          ([ "b" ], (true, "M1"));
          ([ "c" ], (true, "N1"));
        ];
      {|{"errors":[{"message":"Query has complexity of 9000, which exceeds max complexity of 1000"}]}|};
      {|{"data":{"node":null},"errors":[{"type":"NOT_FOUND","path":["node"],"message":"Could not resolve to a node with the global id of 'I_1'"}]}|};
      Printf.sprintf {|{"data":{"node":%s}}|}
        (label_page "I_2" [ "e" ] ~next:(false, "M2"));
      Printf.sprintf {|{"data":{"node":%s}}|}
        (label_page "I_3" [ "f" ] ~next:(false, "N2"));
    ];
  drain_all ~quiet:true "nothing to drain"
    [ three_issues [ ([ "a" ], (false, "L1")) ] ]

(* lookup: objects by their IDs, in chunks of [chunk] IDs. *)
let lookup ?quiet ?chunk title ids answers =
  Printf.printf "==== %s\n" title;
  let client = Script.client ?quiet answers in
  let ids = List.map Id.of_string ids in
  List.iter2
    (fun id -> function
      | Ok (Some t) -> Printf.printf "  %s: %s\n" (Id.to_string id) t
      | Ok None -> Printf.printf "  %s: none\n" (Id.to_string id)
      | Error e ->
          Format.printf "  %s: error: %a@." (Id.to_string id) O.Failure.pp e)
    ids
    (Run_script.lookup
       (Run_script.Client.make ?ids:chunk client)
       (Issue.lookup Issue.title) ids);
  Printf.printf "  %d answers left\n" (List.length client.answers)

let () =
  lookup ~chunk:2 "four IDs, one of them twice, two to a request"
    [ "I_1"; "I_2"; "I_1"; "I_3"; "I_4" ]
    [
      {|{"data":{"nodes":[{"__typename":"Issue","title":"A"},null]},
         "errors":[{"type":"NOT_FOUND","path":["nodes",1],"message":"Could not resolve to a node with the global id of 'I_2'"}]}|};
      {|{"data":{"nodes":[{"__typename":"PullRequest"},null]}}|};
    ];
  lookup ~quiet:true ~chunk:3 "a rejected request, split"
    [ "I_1"; "I_2"; "I_3" ]
    [
      {|{"errors":[{"message":"Query has complexity of 9000, which exceeds max complexity of 1000"}]}|};
      {|{"data":{"nodes":[{"__typename":"Issue","title":"A"}]}}|};
      {|{"errors":[{"message":"Query has complexity of 9000, which exceeds max complexity of 1000"}]}|};
      {|{"data":{"nodes":[{"__typename":"Issue","title":"B"}]}}|};
      {|{"data":{"nodes":[{"__typename":"Issue","title":"C"}]}}|};
    ];
  lookup ~quiet:true "fewer values than IDs" [ "I_1"; "I_2" ]
    [ {|{"data":{"nodes":[{"__typename":"Issue","title":"A"}]}}|} ];
  lookup ~quiet:true "no IDs" [] []

(* Directives of the operation (Graphql_select.Field.directive), such as
   Shopify's @inContext, which GitHub's schema does not have: printed
   once, after the variables; merged when queries are combined; kept on
   the queries of the next pages, under the root and under an object. *)
let in_context ?country ?owner q =
  S.Field.directive "inContext"
    [
      S.Field.opt "country" "CountryCode" Jsont.string country;
      S.Field.opt "owner" "String" Jsont.string owner;
    ]
    q

let cached q = S.Field.directive "cached" [] q

let () =
  let login = Query.viewer User.login in
  query "a directive of the operation" (in_context ~country:"FR" login);
  print_request "compact"
    (Query.request ~compact:true (cached (in_context ~country:"FR" login)));
  query "an argument named as a field's"
    (in_context ~owner:"someone"
       (Query.repository ~owner:"ocaml" ~name:"dune" Repository.name));
  query "the same directive in two queries: once"
    (let+ a = in_context ~country:"FR" login
     and+ b = cached (in_context ~country:"FR" (Query.viewer User.name)) in
     (a, b));
  (match
     Query.request
       (let+ a = in_context ~country:"FR" login
        and+ b = in_context ~country:"DE" login in
        (a, b))
   with
  | _ -> print_endline "== the same directive with other arguments\n  printed?!"
  | exception Invalid_argument m ->
      Printf.printf
        "== the same directive with other arguments\n  Invalid_argument: %s\n" m);
  mutation "on a mutation"
    (S.Field.directive "inContext"
       [ S.Field.arg "country" "CountryCode" Jsont.string "FR" ]
       (Mutation.add_star
          ~input:(Add_star_input.make ~starrable_id:(Id.of_string "R_1") ())
          Add_star_payload.client_mutation_id))

let () =
  print_endline "==== the next pages keep the directive: under Query";
  let names =
    in_context ~country:"FR"
      (Query.search_paged ~first:2 ~query:"language:ocaml" ~type_:`REPOSITORY
         (Search_result_item.on_repository Repository.name))
  in
  let client =
    Script.client
      [
        {|{"data":{"search":{"nodes":[{"__typename":"Repository","name":"dune"}],"pageInfo":{"hasNextPage":true,"endCursor":"S2"}}}}|};
        {|{"data":{"search":{"nodes":[{"__typename":"Repository","name":"opam"}],"pageInfo":{"hasNextPage":false,"endCursor":"S3"}}}}|};
      ]
  in
  match Run_script.query (Run_script.Client.make client) names with
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e
  | Ok page -> (
      match Run_script.drain (Run_script.Client.make client) page with
      | Ok l ->
          Printf.printf "  %s\n"
            (String.concat ", " (List.map (Option.value ~default:"-") l))
      | Error e -> Format.printf "  error: %a@." O.Failure.pp e)

let () =
  print_endline
    "==== the next pages keep the directive: under an object, and in a batch";
  let client =
    Script.client
      [
        first_issues;
        Printf.sprintf
          {|{"data":{"node":{"__typename":"Repository","id":"R_1","issues":%s}}}|}
          (issue_page [ (3, [ "d" ], (true, "L4")) ] ~next:(false, "C3"));
        Printf.sprintf
          {|{"data":{"node_1":{"__typename":"Issue","id":"I_1","labels":%s},"node_2":{"__typename":"Issue","id":"I_3","labels":%s}}}|}
          (labels_json [ "e" ] ~next:(false, "L3"))
          (labels_json [ "f" ] ~next:(false, "L5"));
      ]
  in
  match
    Run_script.query
      (Run_script.Client.make client)
      (in_context ~country:"FR" issues)
  with
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e
  | Ok None -> print_endline "  no repository"
  | Ok (Some (_, issues)) -> (
      match Run_script.drain (Run_script.Client.make client) issues with
      | Error e -> Format.printf "  error: %a@." O.Failure.pp e
      | Ok l ->
          let labels =
            Run_script.drain_all
              (Run_script.Client.make client)
              (List.map snd l)
          in
          List.iter2
            (fun (n, _) -> function
              | Ok names ->
                  Printf.printf "  #%d: %s\n" n (String.concat ", " names)
              | Error e -> Format.printf "  #%d: error: %a@." n O.Failure.pp e)
            l labels;
          Printf.printf "  %d answers left\n" (List.length client.answers))

(* drain_all: the pages of queries with other directives of the operation
   get their next pages in requests of their own; prepare_batch refuses to
   mix them. *)
let () =
  print_endline "==== drain_all: a request for each set of directives";
  let search ?country () =
    let q =
      Query.search_paged ~first:1 ~query:"language:ocaml" ~type_:`REPOSITORY
        (Search_result_item.on_repository Repository.name)
    in
    match country with Some c -> in_context ~country:c q | None -> q
  in
  let page name ~next =
    Printf.sprintf
      {|{"data":{"search":{"nodes":[{"__typename":"Repository","name":%S}],"pageInfo":{"hasNextPage":%b,"endCursor":"S2"}}}}|}
      name next
  in
  let client =
    Script.client ~quiet:true
      [
        page "fr" ~next:true;
        page "de" ~next:true;
        page "plain" ~next:true;
        page "plain 2" ~next:false;
      ]
  in
  let first q =
    match Run_script.query (Run_script.Client.make client) q with
    | Ok p -> p
    | Error _ -> failwith "first page"
  in
  let fr = first (search ~country:"FR" ()) in
  let de = first (search ~country:"DE" ()) in
  let plain = first (search ()) in
  let pages = [ fr; de; plain ] in
  (* The next pages' requests, printed: the plain one first, then by
     country. *)
  client.answers <-
    [
      page "plain 2" ~next:false;
      page "de 2" ~next:false;
      page "fr 2" ~next:false;
    ];
  let results =
    Run_script.drain_all
      (Run_script.Client.make { client with quiet = false })
      pages
  in
  List.iter
    (function
      | Ok names ->
          Printf.printf "  %s\n"
            (String.concat ", " (List.map (Option.value ~default:"-") names))
      | Error e -> Format.printf "  error: %a@." O.Failure.pp e)
    results;
  match
    S.Query.prepare_batch
      (List.map (fun (p : _ S.Page.t) -> Option.get p.next) pages)
  with
  | _ -> print_endline "  a mixed batch: built?!"
  | exception Invalid_argument m ->
      Printf.printf "  a mixed batch: Invalid_argument: %s\n" m

(* A type condition on an interface under another one: Node.on_starrable
   selects the fields of Starrable on the nodes that implement it, a
   repository, and gives None for an issue. *)
let () =
  let stars =
    Query.node ~id:(Id.of_string "R_1")
      (Node.on_starrable Starrable.stargazer_count)
  in
  query "a type condition on an interface" stars;
  let pp = pp_opt (pp_opt Format.pp_print_int) in
  show pp "  on a repository" (O.Query.op stars)
    {|{"data":{"node":{"__typename":"Repository","stargazerCount":3}}}|};
  show pp "  on an issue" (O.Query.op stars)
    {|{"data":{"node":{"__typename":"Issue"}}}|}

(* Fetch: rounds. The first round reads a repository's issues; the second
   looks up the title of each, one of them twice, with a lookup made once
   and with one made each time, beside a query of the viewer: one request,
   one nodes field, the viewer under its own key. *)
let titles = Issue.lookup Issue.title

let fetch_rounds client =
  Run_script.fetch
    (Run_script.Client.make client)
    O.Fetch.(
      let* issues =
        fetch
          (Query.repository ~owner:"ocaml" ~name:"dune"
             (Repository.issues ~first:3
                (Connection.nodes
                   (let+ id = Issue.id and+ number = Issue.number in
                    (id, number)))))
      in
      let ids = List.map fst (Option.value issues ~default:[]) in
      let* titles = map_p (fun id -> fetch_node titles id) ids
      and* again = fetch_node (Issue.lookup Issue.title) (List.hd ids)
      and* login = fetch (Query.viewer User.login) in
      return (titles, again, login))

let () =
  print_endline "==== Fetch: two rounds";
  let client =
    Script.client
      [
        {|{"data":{"repository":{"issues":{"nodes":[{"id":"I_1","number":1},{"id":"I_2","number":2},{"id":"I_1","number":1}]}}}}|};
        {|{"data":{"viewer":{"login":"octocat"},"nodes":[{"__typename":"Issue","title":"A"},{"__typename":"Issue","title":"B"}]}}|};
      ]
  in
  match fetch_rounds client with
  | Ok (titles, again, login) ->
      Printf.printf "  titles %s; again %s; viewer %s; %d answers left\n"
        (String.concat ", " (List.map (Option.value ~default:"-") titles))
        (Option.value again ~default:"-")
        login
        (List.length client.answers)
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e

(* Failures: an ID that names nothing fails the computation, unless catch
   makes it a value; a fetch's failure does not stop its round. *)
let () =
  print_endline "==== Fetch: failures";
  let answers () =
    [
      {|{"data":{"nodes":[{"__typename":"Issue","title":"A"},null]},
         "errors":[{"type":"NOT_FOUND","path":["nodes",1],"message":"Could not resolve to a node with the global id of 'I_9'"}]}|};
    ]
  in
  let ids = [ Id.of_string "I_1"; Id.of_string "I_9" ] in
  let show = function
    | Ok l ->
        String.concat ", "
          (List.map
             (function
               | Ok (Some t) -> t | Ok None -> "none" | Error _ -> "error")
             l)
    | Error e -> Format.asprintf "error: %a" O.Failure.pp e
  in
  let client = Script.client ~quiet:true (answers ()) in
  Printf.printf "  without catch: %s\n"
    (match
       Run_script.fetch
         (Run_script.Client.make client)
         O.Fetch.(map_p (fun id -> fetch_node titles id) ids)
     with
    | Ok l -> String.concat ", " (List.map (Option.value ~default:"none") l)
    | Error e -> Format.asprintf "error: %a" O.Failure.pp e);
  let client = Script.client ~quiet:true (answers ()) in
  Printf.printf "  with catch: %s\n"
    (show
       (Run_script.fetch
          (Run_script.Client.make client)
          O.Fetch.(map_p (fun id -> catch (fetch_node titles id)) ids)))

(* A rejected request is split: each fetch then has its own answer. *)
let () =
  print_endline "==== Fetch: a rejected request, split";
  let client =
    Script.client ~quiet:true
      [
        {|{"errors":[{"message":"Query has complexity of 9000, which exceeds max complexity of 1000"}]}|};
        {|{"data":{"viewer":{"login":"octocat"}}}|};
        {|{"errors":[{"message":"Query has complexity of 9000, which exceeds max complexity of 1000"}]}|};
      ]
  in
  let r =
    Run_script.fetch
      (Run_script.Client.make client)
      O.Fetch.(
        let* login = catch (fetch (Query.viewer User.login))
        and* name =
          catch
            (fetch
               (Query.repository ~owner:"ocaml" ~name:"dune" Repository.name))
        in
        return (login, name))
  in
  match r with
  | Ok (login, name) ->
      let show f = function
        | Ok v -> f v
        | Error e -> Format.asprintf "error: %a" O.Failure.pp e
      in
      Printf.printf "  viewer: %s\n  repository: %s\n" (show Fun.id login)
        (show (Option.value ~default:"-") name)
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e

(* Directives of the operation: a fetch in a country's context and one
   without go in two requests of the same round. *)
let () =
  print_endline "==== Fetch: other directives, other requests";
  let client =
    Script.client
      [
        {|{"data":{"viewer":{"login":"octocat"}}}|};
        {|{"data":{"viewer":{"name":"Octo"}}}|};
      ]
  in
  match
    Run_script.fetch
      (Run_script.Client.make client)
      O.Fetch.(
        let* a = fetch (Query.viewer User.login)
        and* b = fetch (in_context ~country:"FR" (Query.viewer User.name)) in
        return (a, b))
  with
  | Ok (a, b) -> Printf.printf "  %s, %s\n" a (Option.value b ~default:"-")
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e

(* Lookups of other selections: two nodes fields, under their own keys. *)
let () =
  print_endline "==== Fetch: lookups of two selections";
  let client =
    Script.client
      [
        {|{"data":{"nodes_1":[{"__typename":"Issue","title":"A"}],"nodes_2":[{"__typename":"Issue","number":1}]}}|};
      ]
  in
  let id = Id.of_string "I_1" in
  match
    Run_script.fetch
      (Run_script.Client.make client)
      O.Fetch.(
        both (fetch_node titles id) (fetch_node (Issue.lookup Issue.number) id))
  with
  | Ok (t, n) ->
      Printf.printf "  %s, #%d\n"
        (Option.value t ~default:"-")
        (Option.value n ~default:0)
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e

(* map_p over computations of two steps each: two rounds, two requests,
   not two for each element. *)
let () =
  print_endline "==== Fetch: map_p over two steps";
  let client =
    Script.client ~quiet:true
      [
        {|{"data":{"repository_1":{"issue":{"id":"I_1"}},"repository_2":{"issue":{"id":"I_2"}}}}|};
        {|{"data":{"nodes":[{"__typename":"Issue","title":"A"},{"__typename":"Issue","title":"B"}]}}|};
      ]
  in
  let step name =
    O.Fetch.(
      let* id =
        fetch
          (Query.repository ~owner:"ocaml" ~name
             (Repository.issue ~number:1 Issue.id))
      in
      match Option.join id with
      | Some id -> fetch_node titles id
      | None -> return None)
  in
  (match
     Run_script.fetch
       (Run_script.Client.make client)
       (O.Fetch.map_p step [ "dune"; "opam" ])
   with
  | Ok l ->
      Printf.printf "  %s\n"
        (String.concat ", " (List.map (Option.value ~default:"-") l))
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e);
  Printf.printf "  %d answers left\n" (List.length client.answers);
  (* A lone fetch: the document of Query.request. *)
  let q = Query.viewer User.login in
  Printf.printf "  a lone fetch's document is Query.request's: %b\n"
    ((fst (S.Query.prepare_batch [ q ])).query = (Query.request q).query)

(* Fetch.drain: the same rounds and requests as drain_all's first case. *)
let () =
  print_endline "==== Fetch.drain: the labels of three issues, in rounds";
  let client =
    Script.client
      [
        three_issues
          [
            ([ "a"; "b" ], (true, "L2"));
            ([ "c" ], (true, "M1"));
            ([ "d" ], (false, "N1"));
          ];
        Printf.sprintf {|{"data":{"node_1":%s,"node_2":%s}}|}
          (label_page "I_1" [ "e" ] ~next:(true, "L3"))
          (label_page "I_2" [ "f" ] ~next:(false, "M2"));
        Printf.sprintf {|{"data":{"node":%s}}|}
          (label_page "I_1" [ "g" ] ~next:(false, "L4"));
      ]
  in
  match
    Run_script.fetch
      (Run_script.Client.make client)
      O.Fetch.(
        let* r = fetch issues in
        match r with
        | None -> return []
        | Some (_, issues) ->
            map_p
              (fun (n, labels) -> map (fun l -> (n, l)) (catch (drain labels)))
              issues.items)
  with
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e
  | Ok l ->
      List.iter
        (fun (n, r) ->
          match r with
          | Ok names -> Printf.printf "  #%d: %s\n" n (String.concat ", " names)
          | Error e -> Format.printf "  #%d: error: %a@." n O.Failure.pp e)
        l;
      Printf.printf "  %d answers left\n" (List.length client.answers)

(* Fetch's lookups as lookup's: a rejected chunk is split down to single
   IDs, and fewer values than IDs fail the lookups of the chunk. *)
let fetch_lookups ?ids title id_list answers =
  Printf.printf "==== Fetch: %s\n" title;
  let client = Script.client ~quiet:true answers in
  let id_list = List.map Id.of_string id_list in
  (match
     Run_script.fetch
       (Run_script.Client.make ?ids client)
       O.Fetch.(map_p (fun id -> catch (fetch_node titles id)) id_list)
   with
  | Ok l ->
      List.iter2
        (fun id -> function
          | Ok (Some t) -> Printf.printf "  %s: %s\n" (Id.to_string id) t
          | Ok None -> Printf.printf "  %s: none\n" (Id.to_string id)
          | Error e ->
              Format.printf "  %s: error: %a@." (Id.to_string id) O.Failure.pp e)
        id_list l
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e);
  Printf.printf "  %d answers left\n" (List.length client.answers)

let () =
  fetch_lookups ~ids:3 "a rejected chunk, split" [ "I_1"; "I_2"; "I_3" ]
    [
      {|{"errors":[{"message":"Query has complexity of 9000, which exceeds max complexity of 1000"}]}|};
      {|{"data":{"nodes":[{"__typename":"Issue","title":"A"}]}}|};
      {|{"errors":[{"message":"Query has complexity of 9000, which exceeds max complexity of 1000"}]}|};
      {|{"data":{"nodes":[{"__typename":"Issue","title":"B"}]}}|};
      {|{"data":{"nodes":[{"__typename":"Issue","title":"C"}]}}|};
    ];
  fetch_lookups "fewer values than IDs" [ "I_1"; "I_2" ]
    [ {|{"data":{"nodes":[{"__typename":"Issue","title":"A"}]}}|} ]

(* Cost: the rules on the examples of the APIs' documentation, and on
   Shopify's costs as its proxy reported them. Fields of any name, built
   with Field: [conn] has a page size, the others none. *)
let leaf name =
  S.Selection.map ignore (S.Field.scalar name "String" S.Field.named Jsont.json)

let obj ?first ?(typ = "Thing") name subs =
  S.Selection.map ignore
    (S.Field.obj
       ?args:
         (Option.map (fun n -> [ S.Field.arg "first" "Int" Jsont.int n ]) first)
       name typ S.Field.named (S.Selection.list subs))

let edges l = obj "edges" [ obj "node" l ]
let nodes l = obj "nodes" l

let () =
  print_endline "==== Cost";
  let cost title rule q expected =
    let n = S.Cost.estimate rule q in
    Printf.printf "  %s: %d%s\n" title n
      (if n = expected then "" else Printf.sprintf " (expected %d)" expected)
  in
  let github = S.Cost.github ()
  and shopify = S.Cost.shopify ()
  and linear = S.Cost.linear () in
  (* GitHub's "Calculating nodes in a call". *)
  cost "GitHub, simple" github
    (obj "viewer"
       [
         obj ~first:50 "repositories"
           [
             edges
               [
                 leaf "name";
                 obj ~first:10 "issues"
                   [
                     leaf "totalCount"; edges [ leaf "title"; leaf "bodyHTML" ];
                   ];
               ];
           ];
       ])
    550;
  let comments = obj ~first:10 "comments" [ edges [ leaf "bodyHTML" ] ] in
  cost "GitHub, complex" github
    (obj "viewer"
       [
         obj ~first:50 "repositories"
           [
             edges
               [
                 leaf "name";
                 obj ~first:20 "pullRequests"
                   [ edges [ leaf "title"; comments ] ];
                 obj ~first:20 "issues"
                   [
                     leaf "totalCount";
                     edges [ leaf "title"; leaf "bodyHTML"; comments ];
                   ];
               ];
           ];
         obj ~first:10 "followers" [ edges [ leaf "login" ] ];
       ])
    22_060;
  (* Linear's "Understanding query complexity". *)
  let issues ?first () =
    obj ?first ~typ:"IssueConnection" "createdIssues"
      [ nodes [ leaf "id"; leaf "title"; leaf "createdAt" ] ]
  in
  cost "Linear, a user's id" linear (obj "user" [ leaf "id" ]) 2;
  cost "Linear, 50 issues by default" linear (obj "user" [ issues () ]) 66;
  cost "Linear, 10 issues" linear (obj "user" [ issues ~first:10 () ]) 14;
  (* Shopify's Admin API, by its proxy. *)
  let products ?(n = 10) l =
    obj ~first:n "products" [ nodes (leaf "title" :: l) ]
  in
  cost "Shopify, a shop" shopify (obj "shop" [ leaf "name" ]) 1;
  cost "Shopify, 1 product" shopify (products ~n:1 []) 3;
  cost "Shopify, 10 products" shopify (products []) 6;
  cost "Shopify, 149 products" shopify (products ~n:149 []) 12;
  cost "Shopify, 250 products, two objects each" shopify
    (products ~n:250
       [ obj "featuredMedia" [ leaf "id" ]; obj "seo" [ leaf "title" ] ])
    35;
  cost "Shopify, by edges" shopify
    (obj ~first:10 "products" [ edges [ leaf "title" ] ])
    6;
  cost "Shopify, with pageInfo" shopify
    (obj ~first:10 "products"
       [ nodes [ leaf "title" ]; obj "pageInfo" [ leaf "hasNextPage" ] ])
    6;
  cost "Shopify, nested" shopify
    (products [ obj ~first:5 "variants" [ nodes [ leaf "title" ] ] ])
    26;
  cost "Shopify, a page of 0" shopify (products ~n:0 []) 2;
  (* Fields that merge count once. *)
  cost "Shopify, the same field twice" shopify
    (S.Selection.list [ products []; products [] ])
    6;
  (* Of two type conditions, Shopify counts the dearer, and GitHub both. *)
  let conds =
    obj "node"
      [
        S.Selection.map ignore
          (S.Field.on "Product" [ "Product" ] (obj "seo" [ leaf "title" ]));
        S.Selection.map ignore
          (S.Field.on "Collection" [ "Collection" ]
             (obj ~first:10 "products" [ nodes [ leaf "title" ] ]));
      ]
  in
  cost "Shopify, two type conditions" shopify conds 7;
  cost "GitHub, two type conditions" github conds 10

(* Batches by cost: a rule that gives 3 points to a viewer's login and
   the like, with a limit of 10, puts three of these queries in a
   request, and the fourth in another; the big one, over the limit, goes
   alone. *)
let () =
  print_endline "==== Cost: a request holds what the limit allows";
  let rule =
    S.Cost.make ~max:10 (fun f ~sub -> if f.leaf then 1 else 2 + sub)
  in
  let client =
    Script.client ~quiet:true
      [
        {|{"data":{"viewer":{"login":"a"},"repository_1":{"name":"b"},"repository_2":{"name":"c"}}}|};
        {|{"data":{"viewer":{"name":"d"}}}|};
        {|{"data":{"repository":{"issues":{"nodes":[]}}}}|};
      ]
  in
  let big =
    Query.repository ~owner:"ocaml" ~name:"dune"
      (Repository.issues ~first:5
         (Connection.nodes
            (let+ t = Issue.title
             and+ n = Issue.number
             and+ c = Issue.created_at
             and+ s = Issue.state
             and+ u = Issue.url in
             (t, n, c, s, u))))
  in
  Printf.printf "  estimates: %d, and %d for the big one (limit %d)\n"
    (S.Cost.estimate rule (Query.viewer User.login))
    (S.Cost.estimate rule big) (S.Cost.limit rule);
  match
    Run_script.fetch
      (Run_script.Client.make ~cost:rule client)
      O.Fetch.(
        let* ((a, b), (c, d)), e =
          both
            (both
               (both
                  (fetch (Query.viewer User.login))
                  (fetch
                     (Query.repository ~owner:"ocaml" ~name:"dune"
                        Repository.name)))
               (both
                  (fetch
                     (Query.repository ~owner:"ocaml" ~name:"opam"
                        Repository.name))
                  (fetch (Query.viewer User.name))))
            (fetch big)
        in
        return (a, b, c, d, e))
  with
  | Ok (a, b, c, d, e) ->
      Printf.printf "  %s, %s, %s, %s, %d issues; %d answers left\n" a
        (Option.value b ~default:"-")
        (Option.value c ~default:"-")
        (Option.value d ~default:"-")
        (List.length (Option.value e ~default:[]))
        (List.length client.answers)
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e

(* Lookups by cost: a rule that counts a lookup's IDs, with a limit of 2,
   halves a chunk of three. *)
let () =
  print_endline "==== Cost: a lookup's IDs in halves";
  let rule =
    S.Cost.make ~max:2 (fun f ~sub ->
        match List.assoc_opt "ids" f.args with
        | Some (Jsont.Array (l, _)) -> List.length l * (1 + sub)
        | _ -> sub)
  in
  let ids = List.map Id.of_string [ "I_1"; "I_2"; "I_3" ] in
  let answers () =
    [
      {|{"data":{"nodes":[{"__typename":"Issue","title":"A"}]}}|};
      {|{"data":{"nodes":[{"__typename":"Issue","title":"B"},{"__typename":"Issue","title":"C"}]}}|};
    ]
  in
  let client = Script.client (answers ()) in
  (match
     Run_script.fetch
       (Run_script.Client.make ~cost:rule client)
       O.Fetch.(map_p (fun id -> fetch_node titles id) ids)
   with
  | Ok l ->
      Printf.printf "  fetch: %s\n"
        (String.concat ", " (List.map (Option.value ~default:"-") l))
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e);
  let client = Script.client ~quiet:true (answers ()) in
  Printf.printf "  lookup: %s\n"
    (String.concat ", "
       (List.map
          (function Ok (Some t) -> t | Ok None -> "none" | Error _ -> "error")
          (Run_script.lookup
             (Run_script.Client.make ~cost:rule client)
             titles ids)))

(* A rule by which a lookup's IDs cost nothing, under which its chunk is
   over the limit: halving would not lower the estimate, so the chunk
   goes whole, in one request. *)
let () =
  print_endline "==== Cost: IDs that cost nothing";
  let rule = S.Cost.make ~max:2 (fun f ~sub -> if f.leaf then 1 else 2 + sub) in
  let ids = List.map Id.of_string [ "I_1"; "I_2"; "I_3" ] in
  let answer =
    {|{"data":{"nodes":[{"__typename":"Issue","title":"A"},{"__typename":"Issue","title":"B"},{"__typename":"Issue","title":"C"}]}}|}
  in
  let client = Script.client ~quiet:true [ answer ] in
  (match
     Run_script.fetch
       (Run_script.Client.make ~cost:rule client)
       O.Fetch.(map_p (fun id -> fetch_node titles id) ids)
   with
  | Ok l ->
      Printf.printf "  fetch: %s; %d answers left\n"
        (String.concat ", " (List.map (Option.value ~default:"-") l))
        (List.length client.answers)
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e);
  let client = Script.client ~quiet:true [ answer ] in
  let l =
    Run_script.lookup (Run_script.Client.make ~cost:rule client) titles ids
  in
  Printf.printf "  lookup: %s; %d answers left\n"
    (String.concat ", "
       (List.map
          (function Ok (Some t) -> t | Ok None -> "none" | Error _ -> "error")
          l))
    (List.length client.answers)

(* Regression tests: Selection.catch with sibling errors (without masking
   uncaught merged siblings), Lookup.nodes with multiple errors on one node,
   directives propagated through obj/on/cases and compared ignoring Meta.t,
   401/403 not splitting batches, hoisted fetch_node decoding once, and Cost
   edge cases (Linear pageInfo, Shopify nodes(ids:), GitHub saturation). *)
let () =
  print_endline "==== Selection.catch with sibling errors";
  let q_catch =
    let+ r =
      Selection.catch
        (Query.repository ~owner:"ocaml" ~name:"dune"
           (let+ i = Selection.required (Repository.issue ~number:1 Issue.title)
            and+ p = Repository.pull_request ~number:1 Pull_request.title in
            (i, p)))
    and+ v = Query.viewer User.login in
    (r, v)
  in
  show
    (fun ppf (r, v) ->
      Format.fprintf ppf "%a, viewer %s"
        (pp_result
           (pp_opt (fun ppf (i, p) ->
                Format.fprintf ppf "%s/%s" i (Option.value p ~default:"-"))))
        r v)
    "sibling errors inside catch do not leak" (O.Query.op q_catch)
    {|{"data":{"repository":{"issue":null,"pullRequest":null},"viewer":{"login":"octocat"}},
       "errors":[{"message":"no issue","path":["repository","issue"]},
                 {"message":"no pull request","path":["repository","pullRequest"]}]}|};
  let q_merged =
    let+ a =
      Selection.catch
        (Query.repository ~owner:"ocaml" ~name:"dune"
           (Selection.required (Repository.issue ~number:1 Issue.title)))
    and+ b =
      Query.repository ~owner:"ocaml" ~name:"dune"
        (Repository.pull_request ~number:1 Pull_request.title)
    in
    (a, b)
  in
  show
    (fun ppf (a, b) ->
      Format.fprintf ppf "%a, %a"
        (pp_result (pp_opt Format.pp_print_string))
        a
        (pp_opt (pp_opt Format.pp_print_string))
        b)
    "catch does not swallow error of uncaught merged sibling"
    (O.Query.op q_merged)
    {|{"data":{"repository":{"issue":null,"pullRequest":{"title":"P"}}},
       "errors":[{"message":"no issue","path":["repository","issue"]},
                 {"message":"odd","path":["repository","pullRequest","title"]}]}|};
  print_endline "==== Lookup.nodes with multiple errors on one node";
  let sel =
    let+ a = Issue.author Actor.login
    and+ l = Issue.labels ~first:1 (Connection.nodes Label.name) in
    (a, l)
  in
  let ids = [ Id.of_string "I_1"; Id.of_string "I_2" ] in
  show
    (pp_list
       (pp_result
          (pp_opt (fun ppf (a, l) ->
               Format.fprintf ppf "by %s (%d)"
                 (Option.value a ~default:"-")
                 (List.length (Option.value l ~default:[]))))))
    "two errors on node 1 stay isolated to node 1"
    (O.Query.op (Issue.lookup sel ids))
    {|{"data":{"nodes":[
        {"__typename":"Issue","author":{"login":"a"},"labels":{"nodes":[{"name":"bug"}]}},
        {"__typename":"Issue","author":null,"labels":null}]},
       "errors":[{"message":"no author","path":["nodes",1,"author"]},
                 {"message":"no labels","path":["nodes",1,"labels"]}]}|};
  print_endline "==== Directives through obj/on/cases and Meta.t equality";
  let nested_dir =
    Query.node ~id:(Id.of_string "I_1")
      (Node.on_issue (in_context ~country:"FR" Issue.title))
  in
  query "directive propagated through obj and on" nested_dir;
  let parsed_fr =
    Jsont_bytesrw.decode_string Jsont.json {|"FR"|} |> Result.get_ok
  in
  let raw_dir j q =
    S.Field.directive "inContext"
      [ S.Field.arg "country" "CountryCode" Jsont.json j ]
      q
  in
  query "same directive with different Jsont.Meta.t merges"
    (let+ a = in_context ~country:"FR" (Query.viewer User.login)
     and+ b = raw_dir parsed_fr (Query.viewer User.name) in
     (a, b));
  print_endline "==== Hoisted Fetch.fetch_node decodes each chunk once";
  let decodes = ref 0 in
  let counted_title =
    Selection.map
      (fun t ->
        incr decodes;
        t)
      Issue.title
  in
  let get_title = O.Fetch.fetch_node (Issue.lookup counted_title) in
  let client =
    Script.client ~quiet:true
      [
        {|{"data":{"nodes":[{"__typename":"Issue","title":"A"},{"__typename":"Issue","title":"B"},{"__typename":"Issue","title":"C"}]}}|};
      ]
  in
  (match
     Run_script.fetch
       (Run_script.Client.make client)
       (O.Fetch.map_p get_title
          (List.map Id.of_string [ "I_1"; "I_2"; "I_3"; "I_1" ]))
   with
  | Ok l ->
      Printf.printf "  titles: %s; decodes: %d\n"
        (String.concat ", " (List.map (Option.value ~default:"-") l))
        !decodes
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e);
  print_endline "==== HTTP 401 does not split a batch";
  let module Auth_fail = struct
    module Io = Fake.Io

    type client = { mutable calls : int }

    let run c op =
      c.calls <- c.calls + 1;
      R.of_http op ~status:401 {|{"errors":[{"message":"Bad credentials"}]}|}
  end in
  let module Run_auth = O.Make (Auth_fail) in
  let c = { Auth_fail.calls = 0 } in
  (match
     Run_auth.fetch (Run_auth.Client.make c)
       O.Fetch.(
         let* a = catch (fetch (Query.viewer User.login))
         and* b = catch (fetch (Query.viewer User.name))
         and* d =
           catch
             (fetch
                (Query.repository ~owner:"ocaml" ~name:"dune" Repository.name))
         in
         return (a, b, d))
   with
  | Ok (Error (`Failed _), Error (`Failed _), Error (`Failed _)) ->
      Printf.printf "  calls: %d (all `Failed)\n" c.calls
  | Ok _ -> Printf.printf "  unexpected ok (calls %d)\n" c.calls
  | Error e -> Format.printf "  error: %a (calls %d)@." O.Failure.pp e c.calls);
  print_endline "==== Cost edge cases";
  let linear_with_page_info =
    obj "user"
      [
        obj ~first:10 ~typ:"IssueConnection" "createdIssues"
          [
            nodes [ leaf "id"; leaf "title"; leaf "createdAt" ];
            obj "pageInfo" [ leaf "hasNextPage"; leaf "endCursor" ];
          ];
      ]
  in
  Printf.printf "  Linear with pageInfo: %d\n"
    (S.Cost.estimate (S.Cost.linear ()) linear_with_page_info);
  let shopify_nodes =
    Issue.lookup Issue.title (List.map Id.of_string [ "I_1"; "I_2"; "I_3" ])
  in
  Printf.printf "  Shopify nodes(3 IDs): %d\n"
    (S.Cost.estimate (S.Cost.shopify ()) shopify_nodes);
  let deep =
    let rec nest d =
      if d = 0 then leaf "x" else obj ~first:100_000 "c" [ nest (d - 1) ]
    in
    nest 6
  in
  Printf.printf "  GitHub deep overflow saturates positive: %b\n"
    (S.Cost.estimate (S.Cost.github ()) deep > 0)

(* A Fetch.t runs as often as wanted, and twice at once: each run has
   cells of its own for the results of its requests. [Reentrant] starts a
   second run of the same value in the middle of the first one's round,
   between its two requests, as a concurrent runner can: the first run
   still gets its own answers. *)
module Reentrant = struct
  module Io = Fake.Io

  type client = {
    script : Script.client;
    mutable requests : int;
    mutable during_second : (unit -> unit) option;
  }

  let run c op =
    c.requests <- c.requests + 1;
    (if c.requests = 2 then
       match c.during_second with
       | Some f ->
           c.during_second <- None;
           f ()
       | None -> ());
    Script.run c.script op
end

module Run_reentrant = O.Make (Reentrant)

let () =
  print_endline "==== Fetch: a value run twice, and twice at once";
  let login = O.Fetch.fetch (Query.viewer User.login) in
  let stars =
    O.Fetch.fetch
      (Query.repository ~owner:"ocaml" ~name:"dune" Repository.stargazer_count)
  in
  let v = O.Fetch.both login stars in
  let answer login stars =
    [
      Printf.sprintf {|{"data":{"viewer":{"login":%S}}}|} login;
      Printf.sprintf {|{"data":{"repository":{"stargazerCount":%d}}}|} stars;
    ]
  in
  let show name = function
    | Ok (login, stars) ->
        Printf.printf "  %s: %s, %s\n" name login
          (match stars with Some n -> string_of_int n | None -> "-")
    | Error e -> Format.printf "  %s: error: %a@." name O.Failure.pp e
  in
  let client =
    Script.client ~quiet:true (answer "first" 1 @ answer "second" 2)
  in
  show "first run" (Run_script.fetch (Run_script.Client.make ~batch:1 client) v);
  show "second run"
    (Run_script.fetch (Run_script.Client.make ~batch:1 client) v);
  (* The first run's answers, then the second's, which comes in the
     middle of the first. *)
  let script =
    Script.client ~quiet:true
      ([ List.hd (answer "outer" 1) ]
      @ answer "inner" 2
      @ [ List.nth (answer "outer" 1) 1 ])
  in
  let c = { Reentrant.script; requests = 0; during_second = None } in
  let inner = ref None in
  c.during_second <-
    Some
      (fun () ->
        inner :=
          Some (Run_reentrant.fetch (Run_reentrant.Client.make ~batch:1 c) v));
  let outer = Run_reentrant.fetch (Run_reentrant.Client.make ~batch:1 c) v in
  show "outer run" outer;
  Option.iter (show "inner run, during the outer one") !inner;
  (* [both f f]: two fetches of one value, each with its own result, in
     one round: the query is sent twice. *)
  let client =
    Script.client
      [ {|{"data":{"viewer_1":{"login":"a"},"viewer_2":{"login":"b"}}}|} ]
  in
  match
    Run_script.fetch (Run_script.Client.make client) (O.Fetch.both login login)
  with
  | Ok (a, b) -> Printf.printf "  both login login: %s, %s\n" a b
  | Error e -> Format.printf "  both login login: error: %a@." O.Failure.pp e

(* Stopping early: fold_pages_until and fold_next_until ask for no page
   after a `Stop; max_pages fails a drain with `Page_limit rather than
   get more pages. *)
let () =
  print_endline "==== stopping early, and at most so many pages";
  let open_issues after =
    Query.repository ~owner:"ocaml" ~name:"dune"
      (Repository.issues ~first:2 ?after (Connection.page Issue.title))
    |> Connection.or_empty
  in
  let asked = ref [] in
  let answer cursor =
    asked := Option.value cursor ~default:"(first)" :: !asked;
    let nodes, next =
      match cursor with
      | None -> ([ "a"; "b" ], Some "P2")
      | Some "P2" -> ([ "Windows: c"; "d" ], Some "P3")
      | _ -> ([ "e" ], None)
    in
    Printf.sprintf
      {|{"data":{"repository":{"issues":{"nodes":[%s],"pageInfo":{"hasNextPage":%b,"endCursor":%s}}}}}|}
      (String.concat ","
         (List.map (fun t -> Printf.sprintf {|{"title":%S}|} t) nodes))
      (next <> None)
      (match next with Some c -> Printf.sprintf "%S" c | None -> "null")
  in
  (match
     Run_pages.fold_pages_until
       (Run_pages.Client.make answer)
       open_issues
       (fun _ titles ->
         match List.find_opt (String.starts_with ~prefix:"Windows") titles with
         | Some t -> `Stop (Some t)
         | None -> `Continue None)
       None
   with
  | Ok t ->
      Printf.printf "  fold_pages_until: %s; pages asked: %s\n"
        (Option.value t ~default:"none")
        (String.concat ", " (List.rev !asked))
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e);
  let search =
    Query.search_paged ~first:2 ~query:"language:ocaml" ~type_:`REPOSITORY
      (Search_result_item.on_repository Repository.name)
  in
  let answers () =
    [
      {|{"data":{"search":{"nodes":[{"__typename":"Repository","name":"dune"}],"pageInfo":{"hasNextPage":true,"endCursor":"S2"}}}}|};
      {|{"data":{"search":{"nodes":[{"__typename":"Repository","name":"opam"}],"pageInfo":{"hasNextPage":true,"endCursor":"S3"}}}}|};
      {|{"data":{"search":{"nodes":[{"__typename":"Repository","name":"odoc"}],"pageInfo":{"hasNextPage":false,"endCursor":"S4"}}}}|};
    ]
  in
  let names l = String.concat ", " (List.filter_map Fun.id l) in
  let with_first_page f =
    let script = Script.client ~quiet:true (answers ()) in
    let client = Run_script.Client.make script in
    match Run_script.query client search with
    | Error e -> Format.printf "  error: %a@." O.Failure.pp e
    | Ok page ->
        f client page;
        Printf.printf "    %d answers left\n" (List.length script.answers)
  in
  with_first_page (fun client page ->
      match
        Run_script.fold_next_until client page
          (fun acc l ->
            let acc = acc @ l in
            if List.length acc >= 2 then `Stop acc else `Continue acc)
          []
      with
      | Ok l -> Printf.printf "  fold_next_until, two names: %s\n" (names l)
      | Error e -> Format.printf "  error: %a@." O.Failure.pp e);
  List.iter
    (fun max_pages ->
      with_first_page (fun client page ->
          match Run_script.drain client ~max_pages page with
          | Ok l ->
              Printf.printf "  drain ~max_pages:%d: %s\n" max_pages (names l)
          | Error e ->
              Format.printf "  drain ~max_pages:%d: error: %a@." max_pages
                O.Failure.pp e))
    [ 1; 2; 3 ];
  with_first_page (fun client page ->
      match Run_script.drain_all client ~max_pages:2 [ page ] with
      | [ Ok l ] -> Printf.printf "  drain_all ~max_pages:2: %s\n" (names l)
      | [ Error e ] ->
          Format.printf "  drain_all ~max_pages:2: error: %a@." O.Failure.pp e
      | _ -> print_endline "  drain_all: not one result")

(* The budget left: from GitHub's and Linear's headers, and from
   Shopify's extensions, which on_budget gets, throttled or not. *)
let () =
  print_endline "==== the budget left";
  let show name = function
    | None -> Printf.printf "  %s: none\n" name
    | Some (b : O.Budget.t) ->
        let opt = function None -> "-" | Some f -> Printf.sprintf "%.17g" f in
        Printf.printf
          "  %s: remaining %.17g, limit %s, reset %s, restore rate %s, cost %s\n"
          name b.remaining (opt b.limit) (opt b.reset) (opt b.restore_rate)
          (opt b.cost)
  in
  show "GitHub"
    (O.Budget.of_headers
       [
         ("X-RateLimit-Limit", "5000");
         ("X-RateLimit-Remaining", "4990");
         ("X-RateLimit-Reset", "1765000000");
         ("X-RateLimit-Resource", "graphql");
       ]);
  show "Linear"
    (O.Budget.of_headers
       [
         ("X-RateLimit-Requests-Remaining", "2400");
         ("X-Complexity", "120");
         ("X-RateLimit-Complexity-Limit", "3000000");
         ("X-RateLimit-Complexity-Remaining", "2999880");
         ("X-RateLimit-Complexity-Reset", "1765000000500");
       ]);
  show "Linear, requests only"
    (O.Budget.of_headers
       [
         ("X-RateLimit-Requests-Limit", "2500");
         ("X-RateLimit-Requests-Remaining", "2400");
         ("X-RateLimit-Requests-Reset", "1765000000000");
       ]);
  show "no budget"
    (O.Budget.of_headers [ ("content-type", "application/json") ]);
  let cost actual =
    Printf.sprintf
      {|"extensions":{"cost":{"requestedQueryCost":502,"actualQueryCost":%s,"throttleStatus":{"maximumAvailable":2000.0,"currentlyAvailable":%s,"restoreRate":100.0}}}|}
      actual
      (if actual = "null" then "2" else "1548")
  in
  let answer body _ = body in
  let budget_of (c : Pages.client) =
    Run_pages.Client.make ~on_budget:(fun b -> show "on_budget" (Some b)) c
  in
  (match
     Run_pages.query
       (budget_of
          (answer
             (Printf.sprintf {|{"data":{"viewer":{"login":"a"}},%s}|}
                (cost "450"))))
       (Query.viewer User.login)
   with
  | Ok l -> Printf.printf "  viewer: %s\n" l
  | Error e -> Format.printf "  error: %a@." O.Failure.pp e);
  (match
     Run_pages.query
       (budget_of
          (answer
             (Printf.sprintf
                {|{"errors":[{"message":"Throttled","extensions":{"code":"THROTTLED"}}],%s}|}
                (cost "null"))))
       (Query.viewer User.login)
   with
  | Ok l -> Printf.printf "  viewer? %s\n" l
  | Error e -> Format.printf "  throttled: %a@." O.Failure.pp e);
  (* Clearing cost and on_budget via Client.with_cost / Client.with_on_budget. *)
  print_endline "==== clearing client cost and on_budget";
  let called = ref 0 in
  let body =
    Printf.sprintf {|{"data":{"viewer":{"login":"a"}},%s}|} (cost "450")
  in
  let c =
    Run_pages.Client.make
      ~cost:(S.Cost.make ~max:1 (fun _ ~sub -> 1 + sub))
      ~on_budget:(fun _ -> incr called)
      (answer body)
  in
  let c_cleared =
    Run_pages.Client.with_on_budget (Run_pages.Client.with_cost c None) None
  in
  ignore (Run_pages.query c_cleared (Query.viewer User.login));
  Printf.printf "  on_budget calls after clearing: %d\n" !called;
  (* Validation of max_pages < 1. *)
  print_endline "==== max_pages < 1";
  let one_page : string S.Page.t = { items = [ "a" ]; next = None } in
  let check_invalid name f =
    match f () with
    | _ -> Printf.printf "  %s: no error?!\n" name
    | exception Invalid_argument m -> Printf.printf "  %s: %s\n" name m
  in
  let dummy = Run_script.Client.make (Script.client ~quiet:true []) in
  check_invalid "drain ~max_pages:0" (fun () ->
      Run_script.drain dummy ~max_pages:0 one_page);
  check_invalid "drain_all ~max_pages:0" (fun () ->
      Run_script.drain_all dummy ~max_pages:0 []);
  check_invalid "Fetch.drain ~max_pages:(-1)" (fun () ->
      O.Fetch.drain ~max_pages:(-1) one_page);
  (* 2-cycle cursor detection (A -> B -> A) across fold_pages, Page.t, and
     Document.fold_connection. *)
  print_endline "==== 2-cycle cursor detection";
  let cycle_answer cursor =
    let nodes, next =
      match cursor with
      | None -> ([ "a" ], "A")
      | Some "A" -> ([ "b" ], "B")
      | Some "B" -> ([ "c" ], "A")
      | Some _ -> ([ "x" ], "X")
    in
    Printf.sprintf
      {|{"data":{"search":{"nodes":[%s],"pageInfo":{"hasNextPage":true,"endCursor":%S}}}}|}
      (String.concat ","
         (List.map
            (fun n ->
              Printf.sprintf {|{"__typename":"Repository","name":%S}|} n)
            nodes))
      next
  in
  let search_page after =
    Query.search ~first:1 ?after ~query:"x" ~type_:`REPOSITORY
      (Connection.page (Search_result_item.on_repository Repository.name))
  in
  (match
     Run_pages.fold_pages
       (Run_pages.Client.make cycle_answer)
       search_page
       (fun acc l -> acc @ List.filter_map Fun.id l)
       []
   with
  | Ok l -> Printf.printf "  fold_pages: %s\n" (String.concat ", " l)
  | Error e -> Format.printf "  fold_pages error: %a@." O.Failure.pp e);
  let cycle_client = Run_pages.Client.make cycle_answer in
  (match
     Run_pages.query cycle_client
       (Query.search_paged ~first:1 ~query:"x" ~type_:`REPOSITORY
          (Search_result_item.on_repository Repository.name))
   with
  | Error e -> Format.printf "  page query error: %a@." O.Failure.pp e
  | Ok p -> (
      match Run_pages.drain cycle_client p with
      | Ok l ->
          Printf.printf "  drain: %s\n"
            (String.concat ", " (List.filter_map Fun.id l))
      | Error e -> Format.printf "  drain error: %a@." O.Failure.pp e));
  let search_jsont =
    let repo =
      Jsont.Object.map Fun.id
      |> Jsont.Object.mem "name" Jsont.string ~enc:Fun.id
      |> Jsont.Object.skip_unknown |> Jsont.Object.finish
    in
    Jsont.Object.map Fun.id
    |> Jsont.Object.mem "search" (Connection.jsont repo) ~enc:Fun.id
    |> Jsont.Object.finish
  in
  match
    Run_pages.Document.fold_connection cycle_client
      ~query:
        "query($after: String) { search(after: $after) { nodes { name } \
         pageInfo { hasNextPage endCursor } } }"
      search_jsont ~connection:Fun.id
      (fun acc l -> acc @ l)
      []
  with
  | Ok l -> Printf.printf "  fold_connection: %s\n" (String.concat ", " l)
  | Error e -> Format.printf "  fold_connection error: %a@." O.Failure.pp e
