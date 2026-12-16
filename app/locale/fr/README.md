# French (fr)

How Dandelion's UI is translated into French, for anyone (or any agent) adding or changing a key in `app/locale/fr`. Every key of `app/locale/en` must be here too, with the same placeholders, tags and plural forms (`test_translations_complete` in `test/lint_test.rb`).

## Keep exactly as they are

- **Placeholders and tokens:** `%{name}` placeholders, never translated or renamed. Also `%recipient.firstname%` style tokens, `[magic_tags]`, and `%-d %b`-style date format codes (translate only the words around them).
- **HTML:** tags and attributes. Translate the visible text inside tags and the `title`/`alt`/`placeholder` attribute text. Keep `href`, `class` and `onclick`, and keep entities like `&nbsp;` `&middot;` `&rarr;`.
- **Names:** brand and product names: Dandelion, Stripe, PayPal, GoCardless, Zapier, MCP, Bluesky, WhatsApp, Signal, Ethereum, Google, Luma, DeepWiki, iCal, CSV, OpenCollective.
- **Plurals:** `one:` and `other:` (and `zero:` if present). Translate each form.
- **Markdown and emoji:** where present.
- **Exact data:** values that are clearly not prose, such as a URL, an email address, a code sample or a CSV header that programs match.

## Style

- **French as used in France**, natural and modern, like a well-made French website. Follow French typography: a non-breaking space (U+00A0) before `:` `;` `?` `!` and inside « guillemets » where the English has quotation marks in prose; keep straight quotes inside HTML attributes and code.
- **Addressing the user:** "vous", never "tu". "Connectez-vous", "votre profil", "Êtes-vous sûr ?".
- **Labels:** buttons in the infinitive ("Enregistrer", "Supprimer", "Créer un événement"); instructions in the imperative ("Saisissez votre e-mail").
- **Capitalisation:** sentence case. Days and months are lowercase.
- **Gender:** prefer neutral wording; where impossible, use the masculine form rather than inclusive dots ("inscrit·e").
- **Vocabulary:** e-mail, identifiant, mot de passe, télécharger (download), importer (upload), paramètres.
- Not word-for-word: rephrase where French needs it, keeping the meaning and each sentence whole.

## Glossary (use these consistently)

| English | French |
|---|---|
| event | événement |
| organisation | organisation |
| gathering | rassemblement |
| activity | activité |
| local group | groupe local |
| host / co-host | hôte / co-hôte |
| facilitator | animateur |
| ticket / ticket type | billet / type de billet |
| order | commande |
| donation | don |
| contribution | contribution |
| discount code | code de réduction |
| waitlist | liste d'attente |
| check in (verb) / check-in (noun) | enregistrer / enregistrement |
| feedback | avis |
| follower / follow / unfollow | abonné / suivre / ne plus suivre |
| member / membership | membre / adhésion |
| admin | administrateur |
| private session | séance privée |
| boost (an event) | mettre en avant / mise en avant |
| mailer / pmail | newsletter |
| sign in / sign out / sign up | se connecter / se déconnecter / s'inscrire |
| account / profile / dashboard | compte / profil / tableau de bord |
| settings | paramètres |
| save / delete / edit / cancel | enregistrer / supprimer / modifier / annuler |
| timetable | programme |
| rota / shift | planning / créneau |
| team | équipe |
| budget | budget |
| inventory | inventaire |
| refund | remboursement / rembourser |
| payout | versement |
| evergreen event | événement permanent |
| upcoming / past | à venir / passés |
| tag | étiquette |
