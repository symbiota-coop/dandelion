# Security reviews: the detail

The detail behind AGENTS.md's Security reviews section. Read it before reporting a vulnerability, or when you change what forms can set, what reaches libvips, or a rate limit.

## Fields stripped of tags

Every model runs `sanitize_fields` (`models/concerns/core_extensions.rb`) before validation: it strips tags and drops `<` and `>` from `name`, `title` and `subject` (`CoreExtensions::SANITIZED_FIELDS`). So a view or helper that outputs one of these unescaped (e.g. `dropdown_nav`, `ul_nav`, `"#{x.name}".html_safe`, Tribute's mention menu) is not an XSS on its own. Before reporting one, show a write path that skips validation (`set`, `update_one`, `save(validate: false)`) or a field outside that list, and check whether a form can set the field at all (below).

## What forms can set

`mass_assigning` (`app/helpers/helpers.rb`) decides which keys a form can set in two steps:

- By kind of setter, it's an allowlist: only the model's `form_attributes` (`models/concerns/core_extensions.rb`) get through. These are its own fields, less ids, timestamps, foreign keys and attachment storage fields (`image_uid` etc.), plus what the model lists: `assignable_foreign_keys`, attachments and `remove_<attachment>`, nested attributes (each nested record is filtered the same way with its own model) and `virtual_attributes` (setters that aren't fields, like TicketType's `price_or_range`). Everything else is dropped: every other setter Mongoid or Dragonfly generates, like has_many `<name>_ids=` (which re-parents the given records) or `retained_<attachment>=`, and any `attr_accessor` not in `virtual_attributes`
- By field, it's still a denylist: a form can set any of the model's own fields unless it's in `protected_attributes`, which raise. So a new field that forms mustn't set (a cache, a flag only admins or code set) needs adding to `protected_attributes`. List only fields there: keys `form_attributes` already leaves out don't need it (a test in `test/events/permissions_test.rb` checks this)
- A model that lists `permitted_attributes` (Account, EventBoost) uses that list instead of `form_attributes`, so it's an allowlist by field too; Account's includes the `attr_accessor`s `postcode` and `country`

## Escaping and params

- `<%= %>` escapes by default (Padrino `SafeErubi`); look at `<%==`, `.html_safe` and `raw` for XSS
- Templates show people's rich text with `rich_text(html)` (`app/helpers/markup_helpers.rb`: Sanitize::Config::DANDELION, `links: true` to link bare URLs first, `iframes: true` for Sanitize::Config::IFRAMES) and strip names of tags with `strip_html(text)`, never calling Sanitize themselves (`Dandelion/RichText`); emails use `EmailHelper.rich_text`
- `app/helpers/param_helpers.rb` strips Mongo `$` operators from form params (not from JSON request bodies)

## Images

Uploads reach libvips (through Dragonfly, `lib/dragonfly_vips.rb`) only once `ImageSignature` has seen JPEG, PNG, GIF, WebP or HEIC bytes, and the plugin refuses any other loader libvips has (SVG, PDF, TIFF...) and blocks its untrusted ones. Anything new that hands a user's file to libvips needs the same check first. We don't use ImageMagick, which needed a policy to deny SVG, MSL, URL fetches and Ghostscript.

## Rate limits

Don't rate limit by IP (`Dandelion/IpRateLimit`): serious attacks come through residential proxies, from a new IP each request. Nor by account, as accounts are easy to make.

- A route that costs us money or work for each request (an AI call, seconds of a web process) gets a cap for everyone at once, which bounds what it can cost however the requests are spread (`SiteLimit.allow?(:kind)`, `lib/security/site_limit.rb`), whose first request past it emails the admins
- `read_timeout` applies to each read, not the whole reply, so a route that fetches from a server people name also needs an overall deadline and a cap on the reply's size (as Bluesky sign-in has: `lib/auth/atproto_strategy.rb`, `AtprotoOAuth.fetch`)
- One that emails someone is limited by the address on the receiving end (`RecipientLimit`), so a flood aimed at one person stops without holding back everyone

## Emails in other people's words

Anyone can sign up, make an organisation or a gathering and type in anyone's address, so an email that carries what its sender wrote (a subject, text, links) mustn't go through Dandelion's own Mailgun account to people who didn't ask for it unless someone has checked who the sender is:

- An organisation's own words go out only once it's approved (`Organisation#emails_approved?`, `models/concerns/organisation_email_approval.rb`). Until then `Event#email_template` picks the standard email, and the mailer sends nothing (`Pmail#needs_email_approval?`). A new email with an organiser's words needs the same check
- While an event is locked, only those who could unlock it can have it email anyone (`Event.emailer?`)
- A gathering's welcome email goes only to people who asked to join and have confirmed their address (`Membership#welcome_by_email?`)
- Names shown in these standard emails go through `EmailHelper.h_without_links`
