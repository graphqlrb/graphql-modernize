# GQLM402 — redundant `null: true`

Safety: safe, disabled by default. Removes `null: true`, the field default
since 1.13, also from the fields of mutations and subscriptions. Enable this rule explicitly when the style-only diff is acceptable.
Calls containing dynamic keyword expansion (`**options`) are left unchanged
for manual resolution, as are duplicate `null:` options. So are fields with
`resolver:`, `mutation:` or `subscription:`, where `null: true` overrides the
class: without it, the field of a class with `null: false` becomes non-null. If a
class that inherits from `GraphQL::Schema::Field` uses `null` in its
`initialize`, other than to set it to `true`, every offense is manual, because
the class may change the default.
