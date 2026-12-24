# Translation: the detail

The detail behind AGENTS.md's Translation section. Read it when you work on how languages are picked, on emails, on validation messages, form labels and hints, a library's own text, or the checks that catch untranslated text.

## Which language

A page is in the signed in account's language (`Account#locale`, on the profile form), or the one picked from the sidebar's language menu (`POST /locale`, kept in the session and on the account), or the first the browser asks for (Accept-Language), or English (`set_locale`).

Emails are in each recipient's account language, or the current one: `Mailer.deliver` sends a batch per language, so give a translated subject as a lambda (`subject: -> { I18n.t('...') }`), which it calls in each.

`cp` keeps a fragment per language (`Fragment.localized_key`), so clear a fragment with `Fragment.in_every_locale(key)`.

## Dates and times

`to_s(:format)` (`lib/patches/date_formats.rb`) builds them from `dandelion_dates` in `app/locale/dates.yml` (ordinal days and 12-hour times in English, neither in the others) and the month and day names from each language's `date` keys. `strftime` with month or day names (`%b`, `%a`) is always English; `I18n.l(time, format: '...')` isn't.

## Files and keys

`app/locale` mirrors `app/views`, a file per template holding just its keys (`app/locale/events/_nav.yml` for `events/_nav.erb`, `organisations/payments/_mollie.yml` for that partial, `root/contact.yml` for `contact.erb`, directly in `app/views`). Keys that aren't a template's are in one file each, named for their namespace (`models.yml`, `controllers.yml`, `helpers.yml`, `js.yml`, `common.yml`...). `framework.yml` has the text the gems have only in English (dates, numbers, errors), so its keys have no `en:`.

A key holds its text by language, where I18n expects the language at the top of the file. `LocaleFiles` (`lib/locale_files.rb`) turns each file round as I18n loads it (`config/boot.rb`), and fails on a key with text outside a language. Read the files in Ruby with `LocaleFiles.read(path)` (a file by language) or `LocaleFiles.texts(locale)` (every key), as the tests and `script/i18n_verify` do, not with `YAML`. A key can't be named after one of our languages (`de`, `es`...).

To add a language: add it to `Translation::LOCALES` and `I18n.available_locales`, its text to every key, and its style and glossary to `docs/agents/translation`.

A template writes its own keys relatively, `t('.no_feedback')`, which `RelativeTranslationKeys` (`lib/relative_translation_keys.rb`) writes out in full from the template's path as it compiles, so it doesn't matter which template renders a partial (`test_relative_translation_keys`).

A key whose text is one of `common.yml`'s labels in every language uses it instead (`test_common_labels`), and one a language words differently keeps its own, as its context differs.

`test_translation_keys_exist` in `test/lint_test.rb` fails on a literal key that `t`, `I18n.t` or a script's `t` uses and `app/locale` doesn't have. A key missing from `app/locale` raises outside production, so tests catch a mistyped one.

## Validation messages

`errors.add(:capacity, :negative)` names a message in `app/locale/errors.yml`, `errors.messages.<name>` for any model or `mongoid.errors.models.<model>.<name>` for one, which ActiveModel looks up in the record's language (Rails' own, like `:invalid` and `:greater_than, count: 0`, come from the gems and `framework.yml`). Use one that says what you mean before adding a key (`test_validation_messages_shared`); a message only one place gives can stay `I18n.t('models...')`.

Where a language's words agree with the field (gender, number), it says so for that field alone: `errors.attributes.<field>.<name>` or `mongoid.errors.models.<model>.attributes.<field>.<name>`, under just that language, in `errors.yml`.

## Form labels and hints

`lib/form_builder.rb` labels a field with its model's `human_attribute_name`, which reads `mongoid.attributes.<model>.<field>` (`app/locale/mongoid.yml`) and falls back to `attributes.<field>` (`attributes.yml`). It shows the hint under it from `field_hint` (`CoreExtensions`), which reads `hints.<model>.<field>` (`hints.yml`), with `new:` and `edit:` under it where the two forms differ.

- Models don't override `human_attribute_name` or list hints in Ruby (`test_labels_and_hints_in_locale`); only a hint built from values in code comes from the model's `computed_hint(field)`
- The create, update and delete buttons name the model from `lib.form_builder.things`
- A select of values stored in English (genders, statuses, an option's type) shows each in the page's language: `options: [[label, value], ...]`, with the label from the model (`Account.gender_name`, `ActivityApplication.status_name`, `Option.type_name`)

## Emails

Mailgun fills `%recipient.x%` per recipient, but text output with `<%= %>` in an email goes through `EmailHelper.untrusted`, which disables every variable but the public ones (`PUBLIC_RECIPIENT_VARIABLES`), so a sign in code once arrived as `%recipient.token%` (f991ae3a). Leave such variables as bare text in the template, or put them in an `_html` key (`test_translations_complete` fails on one in any other key).

`test/messages/email_templates_test.rb` sends every email in every language and fails on a disabled variable, a tag shown as text or a magic tag left in, and once more in the pseudo-language below, failing on text that isn't from `app/locale`. So a new email needs a case there.

## Libraries' own text

Set from `js.yml` where they load (`forms.js`, `app.js`): flatpickr's (with the month and day names from Ruby's `date` keys, sent with `window.translations`), Coloris', Select2's and DataTables'.

CKEditor's toolbar comes in every language from its own translations, built into `ext/ckeditor.js` (`additionalLanguages` in `ckeditor/webpack.config.js`, which a new language needs adding to; CKEditor calls European Portuguese `pt`), and `wysiwyg.js` picks the page's.

## The checks for untranslated text

- erb_lint's `UntranslatedText` (`.erb_linters/untranslated_text.rb`) flags text between tags and in `placeholder`, `title`, `alt`, `aria-label` and `data-confirm` attributes. Only the staff pages are excluded (`.erb_lint.yml`): never add one back
- The `Dandelion/UntranslatedString` cop flags text in Ruby: a link's or button's text, flash messages, validation messages, options like `button_text:`, `placeholder:`, `hint:` and `data: { confirm: }`, and `strftime` with month or day names
- ESLint (`untranslatedText` in `eslint.config.mjs`) flags strings put into the page with `.text()`, `.html()`, `textContent`, `alert` and the like
- `test/translations/untranslated_pages_test.rb` shows every admin page and the main public ones in a pseudo-language made from English with each letter accented (`PseudoLanguageHelpers`), and fails on text with plain letters left: what none of the checks above can see, like text a helper builds from a field's name. It takes out what the records hold, so names and other data don't count; text that's the same in every language (brand names, each language's own name) is in `SAME_IN_EVERY_LANGUAGE`, with why, and elements marked `translate="no"` are skipped
