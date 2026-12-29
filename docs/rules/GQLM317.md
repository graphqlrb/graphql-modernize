# GQLM317 — nonblocking Dataloader

Safety: manual. `use GraphQL::Dataloader, nonblocking: true` is deprecated. Add
the `async` gem to the Gemfile, then use the class that replaces the option. Test
the sources under load, because fields now run in tasks of `async`.

```ruby
# Before
use GraphQL::Dataloader, nonblocking: true

# After
use GraphQL::Dataloader::AsyncDataloader
```
