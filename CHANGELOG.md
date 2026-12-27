# Changelog

## Unreleased

- GQLM102 converts procs that read arguments such as `args[:id]`, keeps the
  indentation of bodies with several lines, and leaves string literals that span
  lines for manual migration instead of changing their content.
- GQLM402 keeps `null: true` on fields with `resolver:`, `mutation:` or
  `subscription:`. Removing it made the field non-null if the class was.

## 0.1.0 - 2026-08-31

- Initial release.
