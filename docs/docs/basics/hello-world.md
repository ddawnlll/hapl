For printing into stdin we could use print function from stdlib, it autoimports by default 


```hapl
"Hello %s\n" |> printf <| "World!"
```
Don't worry, we're going to learn the piping syntax on the next chapter.
For nerds: `abstraction printf of lambda format of String, args of [AnyType]`