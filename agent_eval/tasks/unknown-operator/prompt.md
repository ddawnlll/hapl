Fix the invalid operator use in main.hapl: Seconds * Seconds is not in the operator table (only Seconds * Int64 is). Rewrite the computation accordingly, keeping the result 42.
