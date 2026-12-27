# Changelog

## Unreleased

- GQLM402 keeps `null: true` on fields with `resolver:`, `mutation:` or
  `subscription:`. Removing it made the field non-null if the class was.

## 0.1.0 - 2026-08-31

- Initial release.
