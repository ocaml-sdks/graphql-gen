(* graphql-gen [--profile NAME] SCHEMA.json DIR: the modules of a schema's
   types, for graphql-select, written to DIR (or printed, with --print). *)

let () =
  let profile = ref "default" and print = ref false and args = ref [] in
  Arg.parse
    [
      ("--profile", Arg.Set_string profile, "NAME  default, github or cloudflare (custom scalars, small arguments)");
      ("--print", Arg.Set print, " print the files on stdout instead of writing them");
    ]
    (fun a -> args := !args @ [ a ])
    "graphql-gen [--profile NAME] SCHEMA.json DIR";
  let profile =
    match Graphql_gen.Profile.find !profile with
    | Some p -> p
    | None ->
        prerr_endline ("graphql-gen: unknown profile " ^ !profile);
        exit 2
  in
  match !args with
  | [ schema ] when !print ->
      List.iter
        (fun (f, s) -> Printf.printf "(* ---- %s ---- *)\n%s" f s)
        (Graphql_gen.Emit.files profile (Graphql_gen.Introspection.of_file schema))
  | [ schema; dir ] ->
      let files = Graphql_gen.Emit.files profile (Graphql_gen.Introspection.of_file schema) in
      if not (Sys.file_exists dir) then Sys.mkdir dir 0o755;
      List.iter (fun (f, s) -> Out_channel.with_open_bin (Filename.concat dir f) (fun oc -> output_string oc s)) files;
      Printf.eprintf "graphql-gen: %d files in %s\n" (List.length files) dir
  | _ ->
      prerr_endline "usage: graphql-gen [--profile NAME] SCHEMA.json DIR";
      exit 2
