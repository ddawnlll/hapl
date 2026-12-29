(* lib/core/sem_ty.ml *)
(** Semantic Type System for HAPL *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Semantic Types                                                               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Full semantic type representation for type inference and checking *)
type t =
  | TUnknown                          (** Not yet inferred *)
  | TInt                              (** Integer type *)
  | TFloat                            (** Floating-point type *)
  | TString                           (** String type *)
  | TBool                             (** Boolean type *)
  | TUnit                             (** Unit type *)
  | TPointer of t * bool              (** Pointer type: *T or *volatile T *)
  | TVar of int                       (** Type variable for unification *)
  | TArrow of t * t                   (** Function type: T1 -> T2 *)
  | TArray of t * int option          (** Array with optional size: [T : n] *)
  | TList of t                        (** Dynamic list: [T] *)
  | TVector of t * int option         (** Mathematical vector: Vector[T : n] *)
  | TTuple of t list                  (** Tuple: (T1, T2, ...) *)
  | TAbstraction of string * t        (** Semantic abstraction: name + underlying type *)
  | TForall of int list * t           (** Polymorphic type: forall a, b . T *)
  | TRecord of (string * t) list      (** Record/struct type: { field1: T1, ... } *)
  | TSum of (string * t list) list    (** Sum/variant type: A(T1) | B(T2) *)
  | TNamed of string                  (** Named type reference (user-defined) *)
  | TError of string                  (** Error type for recovery *)
  | TGeneric of string * t list       (** Applied generic type: Result[Int, String] *)
  | TSemantic of string * t list      (** Semantic type: @Optional[Int] *)
  | TSet of t * string list           (** Set abstraction: Set[T] with element names *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Classification                                                               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Classify whether a type is primitive or an abstraction *)
type classification =
  | Primitive
  | Abstraction of string

let classify = function
  | TInt | TFloat | TString | TBool | TUnit | TPointer _ -> Primitive
  | TAbstraction (name, _) -> Abstraction name
  | _ -> Primitive  (* Arrays, tuples, etc. are structurally primitive *)

let is_primitive ty = 
  match classify ty with
  | Primitive -> true
  | Abstraction _ -> false

let is_abstraction ty =
  match classify ty with
  | Primitive -> false
  | Abstraction _ -> true

(** Get the underlying type from an abstraction *)
let underlying = function
  | TAbstraction (_, inner) -> inner
  | t -> t

(** Get the abstraction name if one exists *)
let abstraction_name = function
  | TAbstraction (name, _) -> Some name
  | _ -> None

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Variable Management                                                     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Counter for fresh type variables *)
let next_tvar = ref 0

(** Generate a fresh type variable *)
let fresh_tvar () =
  let id = !next_tvar in
  incr next_tvar;
  TVar id

(** Reset type variable counter (for testing) *)
let reset_tvar_counter () =
  next_tvar := 0

(** Collect all type variables in a type *)
let rec free_tvars = function
  | TUnknown -> []
  | TInt | TFloat | TString | TBool | TUnit -> []
  | TPointer (t, _) -> free_tvars t
  | TVar id -> [id]
  | TArrow (t1, t2) -> free_tvars t1 @ free_tvars t2
  | TArray (t, _) -> free_tvars t
  | TList t -> free_tvars t
  | TVector (t, _) -> free_tvars t
  | TTuple ts -> List.concat_map free_tvars ts
  | TAbstraction (_, t) -> free_tvars t
  | TForall (bound, t) -> 
      List.filter (fun v -> not (List.mem v bound)) (free_tvars t)
  | TRecord fields -> List.concat_map (fun (_, t) -> free_tvars t) fields
  | TSum variants -> List.concat_map (fun (_, ts) -> List.concat_map free_tvars ts) variants
  | TNamed _ -> []
  | TError _ -> []
  | TGeneric (_, args) -> List.concat_map free_tvars args
  | TSemantic (_, args) -> List.concat_map free_tvars args
  | TSet (t, _) -> free_tvars t

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Substitution                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Type substitution: mapping from type variable IDs to types *)
type subst = (int * t) list

(** Empty substitution *)
let empty_subst : subst = []

(** Apply substitution to a type *)
let rec apply_subst (s : subst) = function
  | TUnknown -> TUnknown
  | TInt -> TInt
  | TFloat -> TFloat
  | TString -> TString
  | TBool -> TBool
  | TUnit -> TUnit
  | TPointer (t, is_vol) -> TPointer (apply_subst s t, is_vol)
  | TVar id -> 
      (match List.assoc_opt id s with
       | Some t -> apply_subst s t
       | None -> TVar id)
  | TArrow (t1, t2) -> TArrow (apply_subst s t1, apply_subst s t2)
  | TArray (t, size) -> TArray (apply_subst s t, size)
  | TList t -> TList (apply_subst s t)
  | TVector (t, dim) -> TVector (apply_subst s t, dim)
  | TTuple ts -> TTuple (List.map (apply_subst s) ts)
  | TAbstraction (name, t) -> TAbstraction (name, apply_subst s t)
  | TForall (bound, t) ->
      (* Don't substitute bound variables *)
      let s' = List.filter (fun (id, _) -> not (List.mem id bound)) s in
      TForall (bound, apply_subst s' t)
  | TRecord fields -> TRecord (List.map (fun (n, t) -> (n, apply_subst s t)) fields)
  | TSum variants -> TSum (List.map (fun (n, ts) -> (n, List.map (apply_subst s) ts)) variants)
  | TNamed n -> TNamed n
  | TError msg -> TError msg
  | TGeneric (name, args) -> TGeneric (name, List.map (apply_subst s) args)
  | TSemantic (name, args) -> TSemantic (name, List.map (apply_subst s) args)
  | TSet (t, elems) -> TSet (apply_subst s t, elems)

(** Compose two substitutions: apply s2 then s1 *)
let compose_subst (s1 : subst) (s2 : subst) : subst =
  let s2' = List.map (fun (id, t) -> (id, apply_subst s1 t)) s2 in
  s1 @ s2'

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Unification                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

exception UnificationError of t * t * string

(** Occurs check: does type variable id occur in type t? *)
let rec occurs id = function
  | TVar id' -> id = id'
  | TArrow (t1, t2) -> occurs id t1 || occurs id t2
  | TArray (t, _) -> occurs id t
  | TPointer (t, _) -> occurs id t
  | TList t -> occurs id t
  | TVector (t, _) -> occurs id t
  | TTuple ts -> List.exists (occurs id) ts
  | TAbstraction (_, t) -> occurs id t
  | TForall (bound, t) -> not (List.mem id bound) && occurs id t
  | TRecord fields -> List.exists (fun (_, t) -> occurs id t) fields
  | TSum variants -> List.exists (fun (_, ts) -> List.exists (occurs id) ts) variants
  | TGeneric (_, args) -> List.exists (occurs id) args
  | TSemantic (_, args) -> List.exists (occurs id) args
  | _ -> false

(** Unify two types, returning a substitution *)
let rec unify t1 t2 : subst =
  match (t1, t2) with
  (* Same base types *)
  | TUnknown, t | t, TUnknown -> [(0, t)]  (* TUnknown unifies with anything *)
  | TInt, TInt -> empty_subst
  | TFloat, TFloat -> empty_subst
  | TString, TString -> empty_subst
  | TBool, TBool -> empty_subst
  | TUnit, TUnit -> empty_subst
  | TPointer (t1, v1), TPointer (t2, v2) when v1 = v2 -> unify t1 t2
  
  (* Type variables *)
  | TVar id, t | t, TVar id ->
      if t = TVar id then empty_subst
      else if occurs id t then
        raise (UnificationError (TVar id, t, "occurs check failed"))
      else [(id, t)]
  
  (* Structural types *)
  | TArrow (a1, r1), TArrow (a2, r2) ->
      let s1 = unify a1 a2 in
      let s2 = unify (apply_subst s1 r1) (apply_subst s1 r2) in
      compose_subst s2 s1
  
  | TArray (t1, size1), TArray (t2, size2) when size1 = size2 ->
      unify t1 t2
  
  | TList t1, TList t2 ->
      unify t1 t2
  
  | TVector (t1, dim1), TVector (t2, dim2) when dim1 = dim2 ->
      unify t1 t2
  
  | TTuple ts1, TTuple ts2 when List.length ts1 = List.length ts2 ->
      List.fold_left2 
        (fun s a b -> compose_subst (unify (apply_subst s a) (apply_subst s b)) s)
        empty_subst ts1 ts2
  
  (* Abstraction types - names must match *)
  | TAbstraction (n1, inner1), TAbstraction (n2, inner2) when n1 = n2 ->
      unify inner1 inner2
  
  (* Record types *)
  | TRecord fields1, TRecord fields2 when List.length fields1 = List.length fields2 ->
      let sorted1 = List.sort (fun (n1, _) (n2, _) -> String.compare n1 n2) fields1 in
      let sorted2 = List.sort (fun (n1, _) (n2, _) -> String.compare n1 n2) fields2 in
      if List.for_all2 (fun (n1, _) (n2, _) -> n1 = n2) sorted1 sorted2 then
        List.fold_left2
          (fun s (_, t1) (_, t2) -> compose_subst (unify (apply_subst s t1) (apply_subst s t2)) s)
          empty_subst sorted1 sorted2
      else
        raise (UnificationError (TRecord fields1, TRecord fields2, "field names don't match"))
  
  (* Named types *)
  | TNamed n1, TNamed n2 when n1 = n2 -> empty_subst
  
  (* Generic/polymorphic types *)
  | TGeneric (n1, args1), TGeneric (n2, args2) 
      when n1 = n2 && List.length args1 = List.length args2 ->
      List.fold_left2 
        (fun s a b -> compose_subst (unify (apply_subst s a) (apply_subst s b)) s)
        empty_subst args1 args2

  (* Semantic types *)
  | TSemantic (n1, args1), TSemantic (n2, args2) 
      when n1 = n2 && List.length args1 = List.length args2 ->
      List.fold_left2 
        (fun s a b -> compose_subst (unify (apply_subst s a) (apply_subst s b)) s)
        empty_subst args1 args2
  
  (* Type mismatch *)
  | t1, t2 ->
      raise (UnificationError (t1, t2, "types do not unify"))

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Pretty Printing                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let rec pp = function
  | TUnknown -> "?"
  | TInt -> "Int"
  | TFloat -> "Float"
  | TString -> "String"
  | TBool -> "Bool"
  | TUnit -> "Unit"
  | TPointer (t, true) -> Printf.sprintf "*volatile %s" (pp t)
  | TPointer (t, false) -> Printf.sprintf "*%s" (pp t)
  | TVar id -> Printf.sprintf "'t%d" id
  | TArrow (t1, t2) -> Printf.sprintf "(%s -> %s)" (pp t1) (pp t2)
  | TArray (t, Some n) -> Printf.sprintf "[%s : %d]" (pp t) n
  | TArray (t, None) -> Printf.sprintf "[%s : ?]" (pp t)
  | TList t -> Printf.sprintf "[%s]" (pp t)
  | TVector (t, Some n) -> Printf.sprintf "Vector[%s : %d]" (pp t) n
  | TVector (t, None) -> Printf.sprintf "Vector[%s]" (pp t)
  | TTuple ts -> Printf.sprintf "(%s)" (String.concat ", " (List.map pp ts))
  | TAbstraction (name, _) -> name
  | TForall (vars, t) -> 
      Printf.sprintf "forall %s. %s" 
        (String.concat ", " (List.map (Printf.sprintf "'t%d") vars))
        (pp t)
  | TRecord fields ->
      Printf.sprintf "{ %s }" 
        (String.concat ", " (List.map (fun (n, t) -> Printf.sprintf "%s: %s" n (pp t)) fields))
  | TSum variants ->
      String.concat " | " 
        (List.map (fun (n, ts) -> 
          if ts = [] then n
          else Printf.sprintf "%s(%s)" n (String.concat ", " (List.map pp ts))) 
        variants)
  | TNamed n -> n
  | TError msg -> Printf.sprintf "Error<%s>" msg
  | TGeneric (name, args) ->
      Printf.sprintf "%s[%s]" name (String.concat ", " (List.map pp args))
  | TSemantic (name, args) ->
      Printf.sprintf "@%s[%s]" name (String.concat ", " (List.map pp args))
  | TSet (t, elems) ->
      Printf.sprintf "Set[%s] { %s }" (pp t) (String.concat ", " elems)

(** Detailed pretty-print including abstraction's underlying type *)
let pp_detailed = function
  | TAbstraction (name, inner) -> Printf.sprintf "%s<%s>" name (pp inner)
  | t -> pp t

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Environment                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Type environment: mapping from names to types *)
module Env = struct
  type env = (string * t) list

  let empty : env = []

  let extend name ty (env : env) : env = (name, ty) :: env

  let lookup name (env : env) : t option =
    List.assoc_opt name env

  let lookup_exn name env =
    match lookup name env with
    | Some t -> t
    | None -> failwith (Printf.sprintf "Unbound identifier: %s" name)

  let mem name env = List.mem_assoc name env

  let remove name env = List.remove_assoc name env

  let to_list (env : env) = env

  let merge env1 env2 = env1 @ env2
end

(** Abstraction registry: tracks defined abstraction types *)
module AbstRegistry = struct
  type entry = {
    name : string;
    underlying : t;
    transforms : (string * t) list;  (* bidirectional transforms to other abstractions *)
  }

  type registry = entry list

  let empty : registry = []

  let register name underlying (reg : registry) : registry =
    { name; underlying; transforms = [] } :: reg

  let lookup name (reg : registry) : entry option =
    List.find_opt (fun e -> e.name = name) reg

  let has_transform from_abst to_abst reg =
    match lookup from_abst reg with
    | Some entry -> List.mem_assoc to_abst entry.transforms
    | None -> false

  let add_transform from_abst to_abst transform_ty reg =
    List.map (fun entry ->
      if entry.name = from_abst then
        { entry with transforms = (to_abst, transform_ty) :: entry.transforms }
      else entry
    ) reg

  let get_underlying name reg =
    match lookup name reg with
    | Some entry -> Some entry.underlying
    | None -> None
end

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Definitions Registry                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Registry for named type definitions *)
module TypeDefs = struct
  type entry = {
    name : string;
    params : int list;  (* Type parameter IDs *)
    body : t;
  }

  type registry = entry list

  let empty : registry = []

  let define name params body reg : registry =
    { name; params; body } :: reg

  let lookup name (reg : registry) : entry option =
    List.find_opt (fun e -> e.name = name) reg

  let expand name (reg : registry) : t option =
    match lookup name reg with
    | Some entry -> Some entry.body
    | None -> None
end

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Unified Context                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Unified context combining all type-related state *)
module Context = struct
  type t = {
    env : Env.env;                    (** Variable -> Type bindings *)
    abstractions : AbstRegistry.registry;  (** Abstraction definitions *)
    type_defs : TypeDefs.registry;    (** Type definitions *)
    scope_depth : int;                (** Current scope depth *)
  }

  let empty = {
    env = Env.empty;
    abstractions = AbstRegistry.empty;
    type_defs = TypeDefs.empty;
    scope_depth = 0;
  }

  (** Enter a new scope *)
  let push_scope ctx = 
    { ctx with scope_depth = ctx.scope_depth + 1 }

  (** Exit current scope (doesn't actually remove bindings - would need shadow tracking) *)
  let pop_scope ctx =
    { ctx with scope_depth = max 0 (ctx.scope_depth - 1) }

  (** Bind a variable *)
  let bind name ty ctx =
    { ctx with env = Env.extend name ty ctx.env }

  (** Lookup a variable *)
  let lookup name ctx = Env.lookup name ctx.env

  (** Lookup a variable, raising if not found *)
  let lookup_exn name ctx = Env.lookup_exn name ctx.env

  (** Check if variable is bound *)
  let is_bound name ctx = Env.mem name ctx.env

  (** Register an abstraction *)
  let register_abstraction name underlying ctx =
    { ctx with abstractions = AbstRegistry.register name underlying ctx.abstractions }

  (** Lookup an abstraction *)
  let lookup_abstraction name ctx = 
    AbstRegistry.lookup name ctx.abstractions

  (** Get underlying type of an abstraction *)
  let abstraction_underlying name ctx =
    AbstRegistry.get_underlying name ctx.abstractions

  (** Check if a transform exists between abstractions *)
  let has_transform from_abst to_abst ctx =
    AbstRegistry.has_transform from_abst to_abst ctx.abstractions

  (** Add a bidirectional transform *)
  let add_transform from_abst to_abst transform_ty ctx =
    { ctx with abstractions = AbstRegistry.add_transform from_abst to_abst transform_ty ctx.abstractions }

  (** Define a type *)
  let define_type name params body ctx =
    { ctx with type_defs = TypeDefs.define name params body ctx.type_defs }

  (** Lookup a type definition *)
  let lookup_type name ctx = TypeDefs.lookup name ctx.type_defs

  (** Expand a named type to its definition *)
  let expand_type name ctx = TypeDefs.expand name ctx.type_defs

  (** Merge two contexts (second takes precedence) *)
  let merge ctx1 ctx2 = {
    env = Env.merge ctx2.env ctx1.env;
    abstractions = ctx2.abstractions @ ctx1.abstractions;
    type_defs = ctx2.type_defs @ ctx1.type_defs;
    scope_depth = max ctx1.scope_depth ctx2.scope_depth;
  }

  (** Pretty-print context for debugging *)
  let pp ctx =
    let env_str = 
      ctx.env 
      |> List.map (fun (n, ty) -> Printf.sprintf "  %s : %s" n (pp ty))
      |> String.concat "\n"
    in
    let abst_str =
      ctx.abstractions
      |> List.map (fun e -> Printf.sprintf "  %s<%s>" e.AbstRegistry.name (pp e.AbstRegistry.underlying))
      |> String.concat "\n"
    in
    Printf.sprintf "Context (depth=%d):\nEnvironment:\n%s\nAbstractions:\n%s"
      ctx.scope_depth env_str abst_str
end

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Conversion Utilities                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Check if two types are compatible (can be unified) *)
let compatible t1 t2 =
  try
    let _ = unify t1 t2 in true
  with UnificationError _ -> false

(** Check if t1 is a subtype of t2 (simplified - structural equality for now) *)
let is_subtype t1 t2 = compatible t1 t2

(** Instantiate a polymorphic type with fresh type variables *)
let instantiate = function
  | TForall (vars, body) ->
      let subst = List.map (fun v -> (v, fresh_tvar ())) vars in
      apply_subst subst body
  | t -> t

(** Generalize a type over free variables not in the context *)
let generalize ctx_free_vars ty =
  let ty_free = free_tvars ty in
  let to_generalize = List.filter (fun v -> not (List.mem v ctx_free_vars)) ty_free in
  if to_generalize = [] then ty
  else TForall (to_generalize, ty)

(** Normalize a type by applying a substitution and simplifying *)
let normalize subst ty =
  apply_subst subst ty

