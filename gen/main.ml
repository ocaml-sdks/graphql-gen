(* graphql-gen --library NAME [--profile NAME] [--keep FILE] SCHEMA.json [DIR]: the modules
   of a schema's types, for graphql-select, written to DIR (or printed,
   with --print); with --keep, of the part of the schema that FILE lists
   (Subset). *)

let () =
  let profile = ref "default"
  and library = ref None
  and print = ref false
  and keep = ref None
  and args = ref [] in
  Arg.parse
    [
      ( "--profile",
        Arg.Set_string profile,
        "NAME  default, github, cloudflare or shopify (custom scalars, small \
         integers)" );
      ( "--library",
        Arg.String (fun n -> library := Some n),
        "NAME  library name, capitalized for canonical type paths" );
      ( "--print",
        Arg.Set print,
        " print the files on stdout instead of writing them" );
      ( "--keep",
        Arg.String (fun f -> keep := Some f),
        "FILE  only the types reachable from the root of queries and from the \
         types that FILE lists, with the fields it lists for them (one type \
         per line, then its fields)" );
    ]
    (fun a -> args := !args @ [ a ])
    "graphql-gen --library NAME [--profile NAME] [--keep FILE] SCHEMA.json \
     [DIR]";
  let profile =
    match Graphql_gen.Profile.find !profile with
    | Some p -> p
    | None ->
        prerr_endline ("graphql-gen: unknown profile " ^ !profile);
        exit 2
  in
  let load schema =
    let s = Graphql_gen.Introspection.of_file schema in
    match !keep with
    | None -> s
    | Some f -> (
        try Graphql_gen.Subset.apply (Graphql_gen.Subset.of_file f) s
        with Failure m | Sys_error m ->
          prerr_endline ("graphql-gen: " ^ m);
          exit 2)
  in
  let library =
    match !library with
    | Some n -> n
    | None ->
        prerr_endline "graphql-gen: --library is required";
        exit 2
  in
  match !args with
  | [ schema ] when !print ->
      List.iter
        (fun (f, s) -> Printf.printf "(* ---- %s ---- *)\n%s" f s)
        (Graphql_gen.Emit.files profile ~library (load schema))
  | [ schema; dir ] ->
      let rec mkdir_p d =
        if not (Sys.file_exists d) then (
          let parent = Filename.dirname d in
          if parent <> d then mkdir_p parent;
          Sys.mkdir d 0o755)
      in
      let files = Graphql_gen.Emit.files profile ~library (load schema) in
      mkdir_p dir;
      List.iter
        (fun (f, s) ->
          Out_channel.with_open_bin (Filename.concat dir f) (fun oc ->
              output_string oc s))
        files;
      Printf.eprintf "graphql-gen: %d files in %s\n" (List.length files) dir
  | _ ->
      prerr_endline
        "usage: graphql-gen --library NAME [--profile NAME] [--keep FILE] \
         SCHEMA.json [DIR]";
      exit 2
