(* native_eio BASE_URL: the GraphQL checks (cases.ml) with openapi-eio. *)
module Api = struct
  include Openapi_runner.Default_api

  let retry_rules = Cases.rules
end

module M = Openapi_eio.Make (Api)
module C = Cases.Make (M.Runner)

module Paced_api = struct
  include Api

  let pacing = Cases.github_pacing
end

module MP = Openapi_eio.Make (Paced_api)
module CP = Cases.Paced (MP.Runner)

let () =
  Eio_main.run @@ fun env ->
  Eio.Switch.run @@ fun sw ->
  Random.self_init ();
  let id = Printf.sprintf "%08x" (Random.bits ()) in
  let conn =
    Openapi_eio.make ~sw ~net:(Eio.Stdenv.net env) ~clock:(Eio.Stdenv.clock env)
      ()
  in
  let base_url = Sys.argv.(1) in
  print_string
    (C.run (M.Client.make ~base_url (Openapi_runner.Headers []) conn) ~id);
  print_string
    (CP.run
       (MP.Client.make ~base_url (Openapi_runner.Headers []) conn)
       ~now:(fun () -> Eio.Time.now (Eio.Stdenv.clock env))
       ~id)
