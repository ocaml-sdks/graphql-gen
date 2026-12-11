(* node node.bc.js BASE_URL: the GraphQL checks (cases.ml) with the fetch
   backend (openapi-lwt-js). *)
module Api = struct
  include Openapi_runner.Default_api

  let retry_rules = Cases.rules
end

module M = Openapi_lwt.Make (Api)
module C = Cases.Make (M.Runner)

module Paced_api = struct
  include Api

  let pacing = Cases.github_pacing
end

module MP = Openapi_lwt.Make (Paced_api)
module CP = Cases.Paced (MP.Runner)

let now () =
  Js_of_ocaml.Js.to_float
    (Js_of_ocaml.Js.Unsafe.fun_call
       (Js_of_ocaml.Js.Unsafe.js_expr "Date.now")
       [||])
  /. 1000.

let () =
  let argv =
    Js_of_ocaml.Js.to_array (Js_of_ocaml.Js.Unsafe.js_expr "process.argv")
  in
  let base_url = Js_of_ocaml.Js.to_string argv.(2) in
  Random.self_init ();
  let id = Printf.sprintf "%08x" (Random.bits ()) in
  Lwt.async (fun () ->
      Lwt.map
        (fun s ->
          print_string s;
          flush stdout)
        (Lwt.bind
           (C.run (M.Client.make ~base_url (Openapi_runner.Headers [])) ~id)
           (fun s ->
             Lwt.map
               (fun p -> s ^ p)
               (CP.run
                  (MP.Client.make ~base_url (Openapi_runner.Headers []))
                  ~now ~id))))
