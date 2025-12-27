(* lib/bindings/std_time.ml *)
(** Zig std.time module bindings for HAPL
    
    Provides time constants and types: Instant, Timer, epoch utilities.
    
    Based on: https://ziglang.org/documentation/master/std/#std.time
*)

module Core = Haplc_core.Core
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Helpers                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let dummy_loc = Parsed.dummy_loc
let mk_ty value : Core.type_expr = { Parsed.loc = dummy_loc; value }

let ty_unit = mk_ty Core.TyUnit
let ty_ident name = mk_ty (Core.TyIdent name)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.time Bindings                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    (* ─────────────────────────────────────────────────────────────────────── *)
    (* Time Constants - Nanoseconds                                             *)
    (* ─────────────────────────────────────────────────────────────────────── *)
    
    mk_binding
      ~hapl_name:"ns_per_us"
      ~zig_path:"std.time.ns_per_us"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Nanoseconds per microsecond (1_000)")
      ();

    mk_binding
      ~hapl_name:"ns_per_ms"
      ~zig_path:"std.time.ns_per_ms"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Nanoseconds per millisecond (1_000_000)")
      ();

    mk_binding
      ~hapl_name:"ns_per_s"
      ~zig_path:"std.time.ns_per_s"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Nanoseconds per second (1_000_000_000)")
      ();

    mk_binding
      ~hapl_name:"ns_per_min"
      ~zig_path:"std.time.ns_per_min"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Nanoseconds per minute")
      ();

    mk_binding
      ~hapl_name:"ns_per_hour"
      ~zig_path:"std.time.ns_per_hour"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Nanoseconds per hour")
      ();

    mk_binding
      ~hapl_name:"ns_per_day"
      ~zig_path:"std.time.ns_per_day"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Nanoseconds per day")
      ();

    mk_binding
      ~hapl_name:"ns_per_week"
      ~zig_path:"std.time.ns_per_week"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Nanoseconds per week")
      ();

    (* ─────────────────────────────────────────────────────────────────────── *)
    (* Time Constants - Microseconds                                            *)
    (* ─────────────────────────────────────────────────────────────────────── *)

    mk_binding
      ~hapl_name:"us_per_ms"
      ~zig_path:"std.time.us_per_ms"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Microseconds per millisecond (1_000)")
      ();

    mk_binding
      ~hapl_name:"us_per_s"
      ~zig_path:"std.time.us_per_s"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Microseconds per second (1_000_000)")
      ();

    mk_binding
      ~hapl_name:"us_per_min"
      ~zig_path:"std.time.us_per_min"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Microseconds per minute")
      ();

    mk_binding
      ~hapl_name:"us_per_hour"
      ~zig_path:"std.time.us_per_hour"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Microseconds per hour")
      ();

    mk_binding
      ~hapl_name:"us_per_day"
      ~zig_path:"std.time.us_per_day"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Microseconds per day")
      ();

    mk_binding
      ~hapl_name:"us_per_week"
      ~zig_path:"std.time.us_per_week"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Microseconds per week")
      ();

    (* ─────────────────────────────────────────────────────────────────────── *)
    (* Time Constants - Milliseconds                                            *)
    (* ─────────────────────────────────────────────────────────────────────── *)

    mk_binding
      ~hapl_name:"ms_per_s"
      ~zig_path:"std.time.ms_per_s"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Milliseconds per second (1_000)")
      ();

    mk_binding
      ~hapl_name:"ms_per_min"
      ~zig_path:"std.time.ms_per_min"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Milliseconds per minute")
      ();

    mk_binding
      ~hapl_name:"ms_per_hour"
      ~zig_path:"std.time.ms_per_hour"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Milliseconds per hour")
      ();

    mk_binding
      ~hapl_name:"ms_per_day"
      ~zig_path:"std.time.ms_per_day"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Milliseconds per day")
      ();

    mk_binding
      ~hapl_name:"ms_per_week"
      ~zig_path:"std.time.ms_per_week"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Milliseconds per week")
      ();

    (* ─────────────────────────────────────────────────────────────────────── *)
    (* Time Constants - Seconds                                                 *)
    (* ─────────────────────────────────────────────────────────────────────── *)

    mk_binding
      ~hapl_name:"s_per_min"
      ~zig_path:"std.time.s_per_min"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Seconds per minute (60)")
      ();

    mk_binding
      ~hapl_name:"s_per_hour"
      ~zig_path:"std.time.s_per_hour"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Seconds per hour (3_600)")
      ();

    mk_binding
      ~hapl_name:"s_per_day"
      ~zig_path:"std.time.s_per_day"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Seconds per day (86_400)")
      ();

    mk_binding
      ~hapl_name:"s_per_week"
      ~zig_path:"std.time.s_per_week"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~is_comptime:true
      ~doc:(Some "Seconds per week")
      ();

    (* ─────────────────────────────────────────────────────────────────────── *)
    (* Types: Instant                                                           *)
    (* ─────────────────────────────────────────────────────────────────────── *)

    (* Instant.now: get current monotonic instant *)
    mk_binding
      ~hapl_name:"instant_now"
      ~zig_path:"std.time.Instant.now"
      ~params:[]
      ~return_type:(ty_ident "Instant")
      ~doc:(Some "Get current monotonic time instant")
      ();

    (* Instant.since: time elapsed since another instant *)
    mk_binding
      ~hapl_name:"instant_since"
      ~zig_path:"std.time.Instant.since"
      ~params:[
        mk_param "self" (ty_ident "Instant");
        mk_param "earlier" (ty_ident "Instant");
      ]
      ~return_type:(ty_ident "u64")
      ~doc:(Some "Get nanoseconds elapsed since an earlier instant")
      ();

    (* Instant.order: compare two instants *)
    mk_binding
      ~hapl_name:"instant_order"
      ~zig_path:"std.time.Instant.order"
      ~params:[
        mk_param "self" (ty_ident "Instant");
        mk_param "other" (ty_ident "Instant");
      ]
      ~return_type:(ty_ident "Order")
      ~doc:(Some "Compare ordering of two instants")
      ();

    (* ─────────────────────────────────────────────────────────────────────── *)
    (* Types: Timer                                                             *)
    (* ─────────────────────────────────────────────────────────────────────── *)

    (* Timer: struct for measuring elapsed time *)
    mk_binding
      ~hapl_name:"timer_start"
      ~zig_path:"std.time.Timer.start"
      ~params:[]
      ~return_type:(ty_ident "Timer")
      ~doc:(Some "Start a new timer")
      ();

    mk_binding
      ~hapl_name:"timer_read"
      ~zig_path:"std.time.Timer.read"
      ~params:[mk_param "self" (ty_ident "Timer")]
      ~return_type:(ty_ident "u64")
      ~doc:(Some "Read timer's elapsed nanoseconds")
      ();

    mk_binding
      ~hapl_name:"timer_reset"
      ~zig_path:"std.time.Timer.reset"
      ~params:[mk_param "self" (ty_ident "Timer")]
      ~return_type:ty_unit
      ~doc:(Some "Reset the timer")
      ();

    mk_binding
      ~hapl_name:"timer_lap"
      ~zig_path:"std.time.Timer.lap"
      ~params:[mk_param "self" (ty_ident "Timer")]
      ~return_type:(ty_ident "u64")
      ~doc:(Some "Read timer value and reset it")
      ();

    (* ─────────────────────────────────────────────────────────────────────── *)
    (* Epoch utilities                                                          *)
    (* ─────────────────────────────────────────────────────────────────────── *)

    mk_binding
      ~hapl_name:"epoch_year"
      ~zig_path:"std.time.epoch.year"
      ~params:[]
      ~return_type:(ty_ident "u16")
      ~is_comptime:true
      ~doc:(Some "Epoch year (1970)")
      ();

    mk_binding
      ~hapl_name:"epoch_secs_to_year_day"
      ~zig_path:"std.time.epoch.EpochSeconds.getEpochDay"
      ~params:[mk_param "secs" (ty_ident "u64")]
      ~return_type:(ty_ident "u64")
      ~doc:(Some "Convert epoch seconds to day number")
      ();

    mk_binding
      ~hapl_name:"epoch_day_to_year_day"
      ~zig_path:"std.time.epoch.EpochSeconds.getDaySeconds"
      ~params:[mk_param "secs" (ty_ident "u64")]
      ~return_type:(ty_ident "u64")
      ~doc:(Some "Get seconds within the day")
      ();

    (* sleep: (nanoseconds: u64) -> void
       Note: This is in std.time namespace but might need os-specific code *)
    mk_binding
      ~hapl_name:"sleep"
      ~zig_path:"std.time.sleep"
      ~params:[mk_param "nanoseconds" (ty_ident "u64")]
      ~return_type:ty_unit
      ~doc:(Some "Sleep for specified nanoseconds")
      ();

    (* milliTimestamp: current time in milliseconds *)
    mk_binding
      ~hapl_name:"milli_timestamp"
      ~zig_path:"std.time.milliTimestamp"
      ~params:[]
      ~return_type:(ty_ident "i64")
      ~doc:(Some "Get current timestamp in milliseconds since epoch")
      ();

    (* microTimestamp: current time in microseconds *)
    mk_binding
      ~hapl_name:"micro_timestamp"
      ~zig_path:"std.time.microTimestamp"
      ~params:[]
      ~return_type:(ty_ident "i64")
      ~doc:(Some "Get current timestamp in microseconds since epoch")
      ();

    (* nanoTimestamp: current time in nanoseconds *)
    mk_binding
      ~hapl_name:"nano_timestamp"
      ~zig_path:"std.time.nanoTimestamp"
      ~params:[]
      ~return_type:(ty_ident "i128")
      ~doc:(Some "Get current timestamp in nanoseconds since epoch")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
