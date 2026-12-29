(* lib/preprocessor/mapping.ml *)

type offset = int

type file_id = string

type loc =
  { file : file_id
  ; line : int
  ; column : int
  }

type span =
  { start_off : offset
  ; end_off : offset
  }

(* A piecewise mapping segment: a contiguous run in the preprocessed output. *)
type segment =
  { pre : span
  ; orig_file : file_id
  ; orig_start_off : offset
  }

(* Index for fast offset -> (line,col) in a given text. *)
type line_index =
  { (* line_starts.(k) = byte offset of start of line (k+1) *)
    line_starts : int array
  }

type t =
  { segments : segment array
  ; orig_index : line_index
  ; pre_index : line_index
  ; orig_text : string
  ; pre_text : string
  }

let build_line_index (s : string) : line_index =
  let starts = ref [0] in
  for i = 0 to String.length s - 1 do
    if s.[i] = '\n' then starts := (i + 1) :: !starts
  done;
  { line_starts = Array.of_list (List.rev !starts) }

let line_col_of_offset (idx : line_index) (off : int) : int * int =
  (* Binary search greatest line_start <= off. *)
  let a = idx.line_starts in
  let lo = ref 0 in
  let hi = ref (Array.length a - 1) in
  while !lo <= !hi do
    let mid = (!lo + !hi) / 2 in
    if a.(mid) <= off then lo := mid + 1 else hi := mid - 1
  done;
  let line0 = max 0 !hi in
  let line = line0 + 1 in
  let col = (off - a.(line0)) + 1 in
  (line, col)

let find_segment (segs : segment array) (pre_off : int) : segment option =
  (* Binary search by seg.pre.start_off / seg.pre.end_off. *)
  let lo = ref 0 in
  let hi = ref (Array.length segs - 1) in
  let res = ref None in
  while !lo <= !hi do
    let mid = (!lo + !hi) / 2 in
    let s = segs.(mid) in
    if pre_off < s.pre.start_off then hi := mid - 1
    else if pre_off >= s.pre.end_off then lo := mid + 1
    else (res := Some s; lo := !hi + 1)
  done;
  !res

let map_pre_off_to_orig_off (m : t) (pre_off : int) : (file_id * int) option =
  match find_segment m.segments pre_off with
  | None -> None
  | Some seg ->
      let delta = pre_off - seg.pre.start_off in
      Some (seg.orig_file, seg.orig_start_off + delta)

let map_pre_off_to_orig_loc (m : t) (pre_off : int) : loc option =
  match map_pre_off_to_orig_off m pre_off with
  | None -> None
  | Some (file, orig_off) ->
      let (line, column) = line_col_of_offset m.orig_index orig_off in
      Some { file; line; column }

