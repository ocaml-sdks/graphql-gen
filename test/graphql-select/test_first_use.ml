(* Codecs built at first use, as graphql-gen's are: a chain of lazy codecs,
   each built when the decoder reaches it, read by a scalar field from two
   domains at once. Without a retry, a domain that reaches a codec while the
   other builds it gets [Lazy.Undefined]. *)
open Graphql_select

type chain = { next : chain option }

let chain_codec () =
  let rec chain i =
    if i = 0 then
      Jsont.rec'
        (lazy
          (Jsont.map
             ~dec:(fun _ -> { next = None })
             ~enc:(fun _ -> None)
             (Jsont.null None)))
    else
      let next = chain (i - 1) in
      Jsont.rec'
        (lazy
          (Jsont.Object.map ~kind:"Chain" (fun next -> { next })
          |> Jsont.Object.mem "next" (Jsont.option next)
               ~enc:(fun r -> r.next)
               ~dec_absent:None
          |> Jsont.Object.finish))
  in
  chain 100

let reply =
  let chain =
    String.concat "" (List.init 100 (fun _ -> {|{"next": |}))
    ^ "null" ^ String.make 100 '}'
  in
  match
    Jsont_bytesrw.decode_string
      (Response.reply_jsont Jsont.json)
      ({|{"data": {"chain": |} ^ chain ^ "}}")
  with
  | Ok r -> r
  | Error e -> failwith e

let () =
  let failures = ref 0 in
  for _ = 1 to 300 do
    let q : chain Query.t =
      Field.scalar "chain" "Chain" Field.(non_null named) (chain_codec ())
    in
    let decode () =
      match Query.decode q reply with
      | Ok _ -> 0
      | Error _ -> 1
      | exception Lazy.Undefined -> 1
    in
    let d = Domain.spawn decode in
    let n = decode () in
    failures := !failures + n + Domain.join d
  done;
  Printf.printf "two domains, 300 new codecs: %d failures\n" !failures;
  (* A codec whose build needs itself: no other build to wait for. *)
  let rec itself = lazy (Lazy.force itself) in
  let q : int Query.t =
    Field.scalar "chain" "Chain" Field.(non_null named) (Jsont.rec' itself)
  in
  match Query.decode q reply with
  | _ -> print_endline "a codec whose build needs itself: decoded?!"
  | exception Lazy.Undefined ->
      print_endline "a codec whose build needs itself: Lazy.Undefined"
