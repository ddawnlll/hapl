(* lib/bindings/gen/gen_std_time.ml *)
(** Generated Zig std.time module bindings for HAPL
    
    Auto-generated from scraped Zig stdlib documentation.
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

let mk_param name ty = Binding.{
  bp_name = name;
  bp_type = ty;
  bp_is_comptime = false;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.time Bindings                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    mk_binding
      ~hapl_name:"instant_now"
      ~zig_path:"std.time.Instant.now"
      ~params:[]
      ~return_type:(ty_ident "error")
      ~doc:(Some "Queries the system for the current moment of time as an Instant. This is not guaranteed to be monotonic or steadily increasing, but for most implementations it is. Returns error.Unsupported when a ...")
      ();

    mk_binding
      ~hapl_name:"instant_order"
      ~zig_path:"std.time.Instant.order"
      ~params:[
        mk_param "self" (ty_ident "Instant");
        mk_param "other" (ty_ident "Instant");
      ]
      ~return_type:(ty_ident "std.math.Order")
      ~doc:(Some "Quickly compares two instances between each other.")
      ();

    mk_binding
      ~hapl_name:"instant_since"
      ~zig_path:"std.time.Instant.since"
      ~params:[
        mk_param "self" (ty_ident "Instant");
        mk_param "earlier" (ty_ident "Instant");
      ]
      ~return_type:(ty_ident "u64")
      ~doc:(Some "Returns elapsed time in nanoseconds since the earlier Instant. This assumes that the earlier Instant represents a moment in time before or equal to self. This also assumes that the time that has pa...")
      ();

    mk_binding
      ~hapl_name:"timer_lap"
      ~zig_path:"std.time.Timer.lap"
      ~params:[
        mk_param "self" (ty_ident "*Timer");
      ]
      ~return_type:(ty_ident "u64")
      ~doc:(Some "Returns the current value of the timer in nanoseconds, then resets it.")
      ();

    mk_binding
      ~hapl_name:"timer_read"
      ~zig_path:"std.time.Timer.read"
      ~params:[
        mk_param "self" (ty_ident "*Timer");
      ]
      ~return_type:(ty_ident "u64")
      ~doc:(Some "Reads the timer value since start or the last reset in nanoseconds.")
      ();

    mk_binding
      ~hapl_name:"timer_reset"
      ~zig_path:"std.time.Timer.reset"
      ~params:[
        mk_param "self" (ty_ident "*Timer");
      ]
      ~return_type:ty_unit
      ~doc:(Some "Resets the timer value to 0/now.")
      ();

    mk_binding
      ~hapl_name:"timer_start"
      ~zig_path:"std.time.Timer.start"
      ~params:[]
      ~return_type:(ty_ident "Error!Timer")
      ~doc:(Some "Initialize the timer by querying for a supported clock. Returns error.TimerUnsupported when such a clock is unavailable. This should only fail in hostile environments such as linux seccomp misuse.")
      ();

    mk_binding
      ~hapl_name:"epoch_day_seconds_get_hours_into_day"
      ~zig_path:"std.time.epoch.DaySeconds.getHoursIntoDay"
      ~params:[
        mk_param "self" (ty_ident "DaySeconds");
      ]
      ~return_type:(ty_ident "u5")
      ~doc:(Some "the number of hours past the start of the day (0 to 23)")
      ();

    mk_binding
      ~hapl_name:"epoch_day_seconds_get_minutes_into_hour"
      ~zig_path:"std.time.epoch.DaySeconds.getMinutesIntoHour"
      ~params:[
        mk_param "self" (ty_ident "DaySeconds");
      ]
      ~return_type:(ty_ident "u6")
      ~doc:(Some "the number of minutes past the hour (0 to 59)")
      ();

    mk_binding
      ~hapl_name:"epoch_day_seconds_get_seconds_into_minute"
      ~zig_path:"std.time.epoch.DaySeconds.getSecondsIntoMinute"
      ~params:[
        mk_param "self" (ty_ident "DaySeconds");
      ]
      ~return_type:(ty_ident "u6")
      ~doc:(Some "the number of seconds past the start of the minute (0 to 59)")
      ();

    mk_binding
      ~hapl_name:"epoch_epoch_day_calculate_year_day"
      ~zig_path:"std.time.epoch.EpochDay.calculateYearDay"
      ~params:[
        mk_param "self" (ty_ident "EpochDay");
      ]
      ~return_type:(ty_ident "YearAndDay")
      ~doc:None
      ();

    mk_binding
      ~hapl_name:"epoch_epoch_seconds_get_day_seconds"
      ~zig_path:"std.time.epoch.EpochSeconds.getDaySeconds"
      ~params:[
        mk_param "self" (ty_ident "EpochSeconds");
      ]
      ~return_type:(ty_ident "DaySeconds")
      ~doc:(Some "Returns the number of seconds into the day as DaySeconds. Use DaySeconds to get information about the time.")
      ();

    mk_binding
      ~hapl_name:"epoch_epoch_seconds_get_epoch_day"
      ~zig_path:"std.time.epoch.EpochSeconds.getEpochDay"
      ~params:[
        mk_param "self" (ty_ident "EpochSeconds");
      ]
      ~return_type:(ty_ident "EpochDay")
      ~doc:(Some "Returns the number of days since the epoch as an EpochDay. Use EpochDay to get information about the day of this time.")
      ();

    mk_binding
      ~hapl_name:"epoch_month_numeric"
      ~zig_path:"std.time.epoch.Month.numeric"
      ~params:[
        mk_param "self" (ty_ident "Month");
      ]
      ~return_type:(ty_ident "u4")
      ~doc:(Some "return the numeric calendar value for the given month i.e. jan=1, feb=2, etc")
      ();

    mk_binding
      ~hapl_name:"epoch_year_and_day_calculate_month_day"
      ~zig_path:"std.time.epoch.YearAndDay.calculateMonthDay"
      ~params:[
        mk_param "self" (ty_ident "YearAndDay");
      ]
      ~return_type:(ty_ident "MonthAndDay")
      ~doc:None
      ();

    mk_binding
      ~hapl_name:"epoch_get_days_in_month"
      ~zig_path:"std.time.epoch.getDaysInMonth"
      ~params:[
        mk_param "year" (ty_ident "Year");
        mk_param "month" (ty_ident "Month");
      ]
      ~return_type:(ty_ident "u5")
      ~doc:(Some "Get the number of days in the given month and year")
      ();

    mk_binding
      ~hapl_name:"epoch_get_days_in_year"
      ~zig_path:"std.time.epoch.getDaysInYear"
      ~params:[
        mk_param "year" (ty_ident "Year");
      ]
      ~return_type:(ty_ident "u9")
      ~doc:None
      ();

    mk_binding
      ~hapl_name:"epoch_is_leap_year"
      ~zig_path:"std.time.epoch.isLeapYear"
      ~params:[
        mk_param "year" (ty_ident "Year");
      ]
      ~return_type:(ty_ident "bool")
      ~doc:None
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
