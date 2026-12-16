# European Portuguese (pt-PT)

How Dandelion's UI is translated into European Portuguese, for anyone (or any agent) adding or changing a key in `app/locale/pt-PT`. Every key of `app/locale/en` must be here too, with the same placeholders, tags and plural forms (`test_translations_complete` in `test/lint_test.rb`).

## Keep exactly as they are

- **Placeholders and tokens:** `%{name}` placeholders, never translated or renamed. Also `%recipient.firstname%` style tokens, `[magic_tags]`, and `%-d %b`-style date format codes (translate only the words around them).
- **HTML:** tags and attributes. Translate the visible text inside tags and the `title`/`alt`/`placeholder` attribute text. Keep `href`, `class` and `onclick`, and keep entities like `&nbsp;` `&middot;` `&rarr;`.
- **Names:** brand and product names: Dandelion, Stripe, PayPal, GoCardless, Zapier, MCP, Bluesky, WhatsApp, Signal, Ethereum, Google, Luma, DeepWiki, iCal, CSV, OpenCollective.
- **Plurals:** `one:` and `other:` (and `zero:` if present). Translate each form.
- **Markdown and emoji:** where present.
- **Exact data:** values that are clearly not prose, such as a URL, an email address, a code sample or a CSV header that programs match.

## Style

- **Spelling:** European Portuguese, post-1990 orthography (Acordo Ortográfico): "ação", "ativo", "direção", "atual", "receção".
- **Vocabulary:** Portugal's, never Brazil's:
  - utilizador, ecrã, ficheiro, telemóvel, equipa, registar-se, iniciar sessão, terminar sessão
  - guardar (save), eliminar (delete), definições (settings), partilhar, transferir (download), carregar (upload)
  - pequeno-almoço, autocarro, morada (address), apelido (surname), palavra-passe, conta bancária, email
  - Avoid gerunds for ongoing action: "a carregar…" not "carregando…".
- **Addressing the user:** formally, using the third person or an implied subject, as Portuguese sites do. Write "Inicie sessão", "o seu perfil", "Tem a certeza?". Never "tu" or "você".
- **Tone:** concise and natural, like a well-made Portuguese website. Not word-for-word: rephrase where Portuguese needs it, but keep the meaning, and keep each sentence whole.
- **Labels:** buttons and short labels stay short. Use infinitive or imperative consistently: buttons in the infinitive ("Guardar", "Eliminar", "Criar evento"), and instructions in the imperative ("Introduza o seu email").
- **Format:** keep the capitalisation style (sentence case) and punctuation, including ellipses "…" and "...", as in the English.
- **Gender:** where English hides it ("You're now a member"), choose a neutral wording ("Passou a ser membro", "É agora membro") rather than o(a).

## Glossary (use these consistently)

| English | Portuguese |
|---|---|
| event | evento |
| organisation | organização |
| gathering | encontro |
| activity | atividade |
| local group | grupo local |
| host / co-host | anfitrião / coanfitrião |
| facilitator | facilitador |
| ticket | bilhete |
| ticket type | tipo de bilhete |
| order | encomenda |
| donation | donativo |
| contribution | contribuição |
| discount code | código de desconto |
| waitlist | lista de espera |
| check in (verb) / check-in (noun) | fazer check-in / check-in |
| feedback | feedback |
| follower / follow / unfollow | seguidor / seguir / deixar de seguir |
| member / membership | membro / adesão |
| admin | administrador |
| private session | sessão privada |
| boost (an event) | destacar / destaque |
| mailer / pmail | newsletter (keep "pmail" only if it's an identifier) |
| sign in / sign out / sign up | iniciar sessão / terminar sessão / registar-se |
| account | conta |
| profile | perfil |
| dashboard | painel |
| timetable | horário |
| rota / shift | escala / turno |
| team | equipa |
| budget | orçamento |
| inventory | inventário |
| refund | reembolso / reembolsar |
| payout | pagamento ao organizador |
| evergreen event | evento permanente |
| online | online |
| upcoming / past | próximos / passados |
| tag | etiqueta |
| carousel | carrossel |
| newsletter subscribers | subscritores |
