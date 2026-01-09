# Type Implementations

## Overview

HAPL uses the `abstracts` keyword to express inheritance relationships and interface implementations. This allows types to declare that they implement specific interfaces or inherit from other types, establishing a semantic relationship between abstractions. The `abstracts` keyword connects implementations to their contracts, enabling polymorphism and code reuse while maintaining abstraction integrity.

## Reference
The `abstracts` keyword is a compiler built-in keyword defined in the type system. See [Type Definitions Reference](/reference/types.md) for complete type system documentation.

## Syntax

### Interface Definition
```hapl
abstraction InterfaceName of Interface which
    | method1: (Type1 -> Type2) abstracts SemanticMeaning
    | method2: (Type3 -> Type4) abstracts SemanticMeaning
    | methodN: (TypeX -> TypeY) abstracts SemanticMeaning
```

### Type Implementation
```hapl
abstraction TypeName of type which
    | field1: Type1 abstracts SemanticMeaning
    | method1: lambda args of Type -> ReturnType: implementation
    | method2: lambda args of Type -> ReturnType: implementation
which abstracts InterfaceName
```
## Examples

### Simple Example

```hapl
# Define an interface for database operations
abstraction DB of Interface which
    | write_log: (Log -> Result[Unit, DbError]) abstracts PersistentLogging
    | get_unique_ips: (Unit -> Result[List[String], DbError]) abstracts VisitorAnalytics

# Implement the interface with SQLite
abstraction SqliteDB of type which
    | connection: SqliteConnection abstracts FileBackedStorage
    | write_log: lambda log of Log -> Result[Unit, DbError]: 
        log |> sqlite_insert <| connection
    | get_unique_ips: lambda unit of Unit -> Result[List[String], DbError]: 
        "SELECT DISTINCT ip FROM logs" |> sqlite_query <| connection
which abstracts DB

# Instantiate the implementation
abstraction my_db of SqliteDB which "blog.db" |> init |> SqliteDB
```

### Complex Example

```hapl
# Payment processor interface
abstraction PaymentProcessor of Interface which
    | process_payment: (Payment -> Result[TransactionId, PaymentError]) abstracts FinancialTransaction
    | refund: (TransactionId -> Result[Unit, PaymentError]) abstracts FinancialReversal
    | verify_account: (AccountId -> Result[Account, VerificationError]) abstracts AccountValidation

# Stripe implementation
abstraction StripeProcessor of type which
    | api_key: String abstracts ThirdPartyAPIKey
    | process_payment: lambda payment of Payment -> Result[TransactionId, PaymentError]: 
        payment |> stripe_api <| api_key <| "charges"
    | refund: lambda txn_id of TransactionId -> Result[Unit, PaymentError]: 
        txn_id |> stripe_api <| api_key <| "refunds"
    | verify_account: lambda account_id of AccountId -> Result[Account, VerificationError]: 
        account_id |> stripe_api <| api_key <| "accounts"
which abstracts PaymentProcessor

# PayPal implementation
abstraction PayPalProcessor of type which
    | client_id: String abstracts ThirdPartyAPIKey
    | secret: String abstracts ThirdPartySecret
    | process_payment: lambda payment of Payment -> Result[TransactionId, PaymentError]: 
        payment |> paypal_api <| client_id <| secret <| "payments"
    | refund: lambda txn_id of TransactionId -> Result[Unit, PaymentError]: 
        txn_id |> paypal_api <| client_id <| secret <| "refunds"
    | verify_account: lambda account_id of AccountId -> Result[Account, VerificationError]: 
        account_id |> paypal_api <| client_id <| secret <| "accounts"
which abstracts PaymentProcessor

# Existential type for polymorphism
abstraction AnyPaymentProcessor of existential which
    | PaymentProcessor: Interface
    | impl: PaymentProcessor
which abstracts PolymorphicPayment

# Factory function with existential return type
abstraction create_processor of lambda provider of String, credentials of Credentials -> AnyPaymentProcessor:
    match provider with
    | "stripe" -> AnyPaymentProcessor {
        PaymentProcessor: StripeProcessor,
        impl: credentials.api_key |> init |> StripeProcessor
      }
    | "paypal" -> AnyPaymentProcessor {
        PaymentProcessor: PayPalProcessor,
        impl: (credentials.client_id, credentials.secret) |> init |> PayPalProcessor
      }
    | _ -> "Unknown payment provider" |> error
```

## Compiler Guarantees

### Interface Compliance
```hapl
ensures forall implementation I, interface F.
    claims(I abstracts F) implies
    verify(all_methods(F) implemented_by I) at_compile_time
```
All methods declared in an interface must be implemented by any type claiming to abstract that interface.

### Semantic Consistency
```hapl
ensures forall method M, abstraction A.
    M abstracts A implies
    semantic_meaning(M) == semantic_meaning(A)
```
Methods that abstract a semantic concept must preserve that semantic meaning in their implementation.

### Type Safety
```hapl
ensures forall implementation I, interface F.
    I abstracts F implies
    forall method m in F.
        type_signature(I.m) compatible_with type_signature(F.m)
```
Method signatures in implementations must be compatible with the interface declarations.

### Abstraction Preservation
```hapl
ensures forall instance i of Type, interface F.
    i : Type && Type abstracts F implies
    can_use(i) as F
```
Instances of types that abstract an interface can be used wherever that interface is expected.

### Existential Type Safety
```hapl
ensures forall existential E, interface F.
    E.impl : E.Type && E.Type abstracts F implies
    can_access(E.impl) only_through F
```
Existential types hide implementation details, exposing only the interface contract.

### Transitive Abstraction
```hapl
ensures forall types A, B, C.
    (A abstracts B && B abstracts C) implies
    A abstracts C
```
Abstraction relationships are transitive, allowing interface hierarchies.

### No Circular Dependencies
```hapl
ensures forall types A, B.
    (A abstracts B) implies
    not (B abstracts A)
```
Circular abstraction relationships are prevented at compile time.

### Complete Implementation
```hapl
ensures forall implementation I, interface F.
    I abstracts F implies
    forall required_method m in F.
        exists implementation of m in I
```
All required methods from an interface must have implementations; partial implementations are not allowed.

