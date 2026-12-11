(* native BASE_URL: the GraphQL checks (cases.ml) with openapi-lwt (curl;
   native_cohttp: cohttp-lwt-unix). *)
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

let () =
  Random.self_init ();
  let id = Printf.sprintf "%08x" (Random.bits ()) in
  let base_url = Sys.argv.(1) in
  print_string
    (Lwt_main.run
       (C.run (M.Client.make ~base_url (Openapi_runner.Headers [])) ~id));
  print_string
    (Lwt_main.run
       (CP.run
          (MP.Client.make ~base_url (Openapi_runner.Headers []))
          ~now:Unix.gettimeofday ~id))
