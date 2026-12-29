Fix the contract violation in main.hapl: the call to divide violates its `requires b != 0` precondition with a statically disproven argument.
