(* native_async BASE_URL: the GraphQL checks (cases.ml) with openapi-async. *)
module Api = struct
  include Openapi_runner.Default_api

  let retry_rules = Cases.rules
end

module M = Openapi_async.Make (Api)
module C = Cases.Make (M.Runner)

module Paced_api = struct
  include Api

  let pacing = Cases.github_pacing
end

module MP = Openapi_async.Make (Paced_api)
module CP = Cases.Paced (MP.Runner)

let () =
  Random.self_init ();
  let id = Printf.sprintf "%08x" (Random.bits ()) in
  Async_unix.Thread_safe.block_on_async_exn (fun () ->
      let base_url = Sys.argv.(1) in
      Async_kernel.Deferred.bind
        (C.run (M.Client.make ~base_url (Openapi_runner.Headers [])) ~id)
        ~f:(fun s ->
          print_string s;
          Async_kernel.Deferred.map ~f:print_string
            (CP.run
               (MP.Client.make ~base_url (Openapi_runner.Headers []))
               ~now:Unix.gettimeofday ~id)))
