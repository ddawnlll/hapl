(* lib/gen_bindings/gen_bindings_cli.ml *)
(** CLI for generating bindings from JSON files *)

let usage = {|Usage: gen_bindings_cli <json_file> <module_name> <output_dir> [hapl_output_dir]

Example:
  gen_bindings_cli scripts/output/bindings_*.json time lib/bindings/gen std
|}

let () =
  if Array.length Sys.argv < 4 then begin
    print_endline usage;
    exit 1
  end;
  
  let json_file = Sys.argv.(1) in
  let module_name = Sys.argv.(2) in
  let output_dir = Sys.argv.(3) in
  let hapl_output_dir = if Array.length Sys.argv > 4 then Some Sys.argv.(4) else None in
  
  Printf.printf "Parsing %s for module '%s'...\n%!" json_file module_name;
  
  let bindings = Gen_bindings.Json_parser.parse_module_from_file json_file module_name in
  
  if bindings = [] then begin
    Printf.printf "No bindings found for module '%s'\n" module_name;
    exit 1
  end;
  
  Printf.printf "Found %d bindings\n%!" (List.length bindings);
  
  let output_file = Gen_bindings.Codegen.generate_module_file ~output_dir ~module_name bindings in
  Printf.printf "Generated OCaml: %s\n%!" output_file;

  match hapl_output_dir with
  | Some dir ->
      let hapl_file = Gen_bindings.Codegen.generate_hapl_stdlib_file ~output_dir:dir ~module_name bindings in
      Printf.printf "Generated HAPL:  %s\n%!" hapl_file
  | None -> ()
