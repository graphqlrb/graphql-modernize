# GQLM304 — error bubbling

Safety: manual. `error_bubbling(true)` is deprecated without a direct
replacement. Test validation error responses before removing the setting.

`error_bubbling(false)` is deprecated too, and logs a warning when the schema
loads. Remove it, because `false` is the default. Only a schema whose parent
class sets it to `true` still needs it.
