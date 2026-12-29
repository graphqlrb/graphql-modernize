# GQLM102 — `resolve:` field option

Safety: unsafe. With `--unsafe`, a self-contained three-argument lambda is
moved to an instance resolver method and legacy `obj` / `ctx` references become
`object` / `context`. The generated method accepts and ignores extra keyword
arguments, matching a legacy proc that did not read `args`. A proc that reads
arguments as `args[:id]` or `args["id"]` becomes a method with `**args`. Only
lowercase keys without underscores are converted: legacy `args` used the GraphQL
name (`args[:userId]`), while a method receives the Ruby name (`args[:user_id]`).
Other uses of `args`, literal keys read from other values than `args` and `ctx`,
string literals that span lines, heredocs in a lambda on one line, captured locals, nested blocks, bare calls,
dynamic field names, and method-name collisions are reported as manual because
an automatic rewrite could change their meaning. Static declarations made with
`attr`, `alias`, or `define_method` also count as existing methods. Duplicate
`resolve:` options and calls containing dynamic keyword expansion (`**options`)
are also left unchanged for manual resolution. So are fields named after a
built-in method, such as `class` or `hash`: a method of that name would replace
it, and `def class` breaks every field of the type. Move their logic to a method
of another name and pass it as `resolver_method:`.
