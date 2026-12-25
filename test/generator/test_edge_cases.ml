(* Regression tests for graphql-gen edge cases: empty input object,
   directivesKey field on Query, ID column in Filter, optional Non_null
   argument with default keeping !, required last not emitting _paged, and
   Subset duplicate lines for the same type. *)

open Edge_cases
open Selection

let () =
  let q =
    let+ dk = Query.directives_key_2
    and+ items =
      Query.items ~limit:5 ~empty:(Empty_input.make ())
        ~filter:
          (Id_filter.make
             Filter.
               [
                 eq Id_filter.account_id (Id.of_string "A1");
                 in_ Id_filter.account_id [ Id.of_string "A2" ];
               ])
        ()
    in
    (dk, items)
  in
  let r = Query.request q in
  print_string r.query;
  List.iter
    (fun (k, v) ->
      Printf.printf "  $%s = %s\n" k
        (Result.get_ok (Jsont_bytesrw.encode_string Jsont.json v)))
    r.variables;
  (* Graphql_select.Query.directives_key is not shadowed. *)
  Printf.printf "directives_key: %S\n" (Query.directives_key q);
  (* Subset: duplicate lines for the same type combine their fields, and
     invalid fields on any line fail even alongside an all-fields line. *)
  let schema = Graphql_gen.Introspection.of_file "edge_cases/schema.json" in
  let keep =
    Graphql_gen.Subset.of_string "Query directivesKey\nQuery items\n"
  in
  let sub = Graphql_gen.Subset.apply keep schema in
  let query_type =
    List.find
      (fun (t : Graphql_gen.Introspection.full_type) -> t.name = "Query")
      sub.types
  in
  Printf.printf "subset Query fields: %s\n"
    (String.concat ", "
       (List.map
          (fun (f : Graphql_gen.Introspection.field) -> f.name)
          query_type.fields));
  let bad = Graphql_gen.Subset.of_string "Query\nQuery nope\n" in
  match Graphql_gen.Subset.apply bad schema with
  | _ -> print_endline "bad keep: succeeded?!"
  | exception Failure m -> Printf.printf "bad keep: %s\n" m
