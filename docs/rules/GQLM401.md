# GQLM401 — redundant `required: true`

Safety: safe, disabled by default. Removes `required: true`, the argument
default since 1.13. Enable this rule explicitly when the style-only diff is
acceptable. Calls containing dynamic keyword expansion (`**options`) are left
unchanged for manual resolution, as are duplicate `required:` options. If a class
that inherits from `GraphQL::Schema::Argument` uses `required` in its
`initialize`, other than to set it to `true`, every offense is manual, because
the class may change the default.
