# GQLM502 — page size settings

Safety: unsafe, detection only. Review `default_max_page_size` and split the
intent between `default_page_size` and `max_page_size`; one automatic mapping
would not preserve every application's behavior. A schema that also calls
`default_page_size` is not reported.
