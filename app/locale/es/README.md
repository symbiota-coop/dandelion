# Spanish (es)

How Dandelion's UI is translated into Spanish, for anyone (or any agent) adding or changing a key in `app/locale/es`. Every key of `app/locale/en` must be here too, with the same placeholders, tags and plural forms (`test_translations_complete` in `test/lint_test.rb`).

## Keep exactly as they are

- **Placeholders and tokens:** `%{name}` placeholders, never translated or renamed. Also `%recipient.firstname%` style tokens, `[magic_tags]`, and `%-d %b`-style date format codes (translate only the words around them).
- **HTML:** tags and attributes. Translate the visible text inside tags and the `title`/`alt`/`placeholder` attribute text. Keep `href`, `class` and `onclick`, and keep entities like `&nbsp;` `&middot;` `&rarr;`.
- **Names:** brand and product names: Dandelion, Stripe, PayPal, GoCardless, Zapier, MCP, Bluesky, WhatsApp, Signal, Ethereum, Google, Luma, DeepWiki, iCal, CSV, OpenCollective.
- **Plurals:** `one:` and `other:` (and `zero:` if present). Translate each form.
- **Markdown and emoji:** where present.
- **Exact data:** values that are clearly not prose, such as a URL, an email address, a code sample or a CSV header that programs match.

## Style

- **Spanish as used in Spain**, natural and modern, like a well-made Spanish website: ordenador, móvil, correo electrónico (or "email"), descargar, subir, ajustes/configuración.
- **Addressing the user:** "tú", as most Spanish websites and apps do: "Inicia sesión", "tu perfil", "¿Seguro que quieres…?". Never "usted" or "vosotros".
- **Labels:** buttons in the infinitive ("Guardar", "Eliminar", "Crear evento"); instructions in the imperative ("Introduce tu email").
- **Punctuation:** opening ¿ and ¡. Sentence case; days and months lowercase.
- **Gender:** prefer neutral wording ("Te has unido", "personas asistentes" only if natural); otherwise the generic masculine, no "@" or "x".
- Not word-for-word: rephrase where Spanish needs it, keeping the meaning and each sentence whole.

## Glossary (use these consistently)

| English | Spanish |
|---|---|
| event | evento |
| organisation | organización |
| gathering | encuentro |
| activity | actividad |
| local group | grupo local |
| host / co-host | anfitrión / coanfitrión |
| facilitator | facilitador |
| ticket / ticket type | entrada / tipo de entrada |
| order | pedido |
| donation | donación |
| contribution | contribución |
| discount code | código de descuento |
| waitlist | lista de espera |
| check in (verb) / check-in (noun) | registrar la entrada / check-in |
| feedback | valoraciones / opiniones |
| follower / follow / unfollow | seguidor / seguir / dejar de seguir |
| member / membership | miembro / membresía |
| admin | administrador |
| private session | sesión privada |
| boost (an event) | destacar / destacado |
| mailer / pmail | newsletter |
| sign in / sign out / sign up | iniciar sesión / cerrar sesión / registrarse |
| account / profile / dashboard | cuenta / perfil / panel |
| settings | ajustes |
| save / delete / edit / cancel | guardar / eliminar / editar / cancelar |
| timetable | programa |
| rota / shift | cuadrante / turno |
| team | equipo |
| budget | presupuesto |
| inventory | inventario |
| refund | reembolso / reembolsar |
| payout | pago al organizador |
| evergreen event | evento permanente |
| upcoming / past | próximos / pasados |
| tag | etiqueta |
