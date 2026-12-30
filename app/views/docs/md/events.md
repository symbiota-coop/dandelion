## Creating an event

### If you don't already have a Dandelion account

Check out the video below, which does assume you have a [Stripe](https://stripe.com/) account.

<div class="raw-html-embed"><video src="/videos/how_to_create_an_event.mp4" poster="/videos/how_to_create_an_event.jpg" controls preload="none" playsinline class="w-100 rounded mb-3" title="How to create an event on Dandelion"></video></div>

> Hi, I'm going to show you how easy it is to set up an event on Dandelion. Start by clicking 'List an event'.
>
> First you'll need to create an account. Fill in some personal details and click 'Sign up'.
>
> OK, you're in! All events on Dandelion are listed under an organisation. Fill in some details of the organisation and click 'Save and continue'.
>
> Connect your Stripe account and click 'Update organisation'.
>
> OK, your organisation is ready! Now let's create an event. Provide an event title, and start and end time.
>
> Click 'Description and confirmation email', and provide an event description and any extra info for the order confirmation email.
>
> Click 'Tickets', and add some ticket types.
>
> Fill in the ticket type name, price and quantity.
>
> That'll do for now - click the final tab and then 'Create event'.
>
> You're done!

<p class="action"><a href="https://dandelion.events/events/new">List an event</a></p>

### If you already have a Dandelion account

Events in Dandelion must be created under an Organisation. (See [Organisations](/docs/organisations) for details on how to create an Organisation.)

- Go to your organisation's page
- Click the organisation dropdown at the top of the main window and select Create an event
- Provide the required details and click Create event, which appears from the Tickets tab onwards (the tabs after it are optional, and you can change them later). If your organisation uses revenue sharing, it's on the last tab, Revenue. You will then notice a new dropdown containing further admin options for your event at the top of the main window.

While you are creating an event, Dandelion autosaves a draft. If you leave and come back via **Drafts** on the create-event page, the form is restored including ticket types and ticket groups. <!-- claim: draft-autosave-restores-tickets --> (You still need to save the event before you can assign ticket types to new ticket groups.)

## Customising the thank you page

After someone books, they see a thank you page on Dandelion (unless you've set a redirect URL under **Everything else**). <!-- claim: thank-you-redirect-url --> Under **Appearance**, you can add **Thank you text** to show a custom message on that page—for example a welcome note or a link to a community group. <!-- claim: thank-you-text-shown --> Leave it blank to keep the default thank you page.

Meta and Google Ads purchase conversions also fire on this page (see [Organisations](/docs/organisations#analytics)). <!-- claim: purchase-conversions-on-thank-you-page --> You can also set a pixel or Google Ads conversion on an individual event under **Integrations**; if both organisation and event values are set and different, events are sent to both.

## Let attendees choose how much to pay

To let your attendees choose how much to pay for a ticket type:

- Leave the 'Price or range' field of a ticket type blank to allow attendees to pay any amount <!-- claim: pay-any-amount-when-price-blank -->
- Enter two numbers separated by a dash to create a slider e.g. 5-50 creates a slider where attendees can choose to pay any amount between £5–50 ($/€/etc) <!-- claim: price-range-slider -->

## Ticket places and capacity

Each ticket type has a **Quantity** (how many of that ticket you want to sell) and **Takes up** (how many places each of those tickets takes up in the event's total capacity and any ticket group capacity).

Each ticket takes up 1 place by default. <!-- claim: places-default-one --> Set it to:

- **0 places** for add-on tickets that should not count towards venue capacity, such as meals <!-- claim: zero-place-add-ons -->
- **1 place** (the default) for a standard ticket
- **2 places** for a couples ticket <!-- claim: two-place-couples-tickets -->

If you set a total capacity on the event or on a ticket group, Dandelion counts the places tickets take up rather than the number of tickets sold. <!-- claim: capacity-counts-places -->

### Role balance (linked ticket type quantity)

To release tickets of one type based on sales of another, put a formula at the end of the ticket type **Description**:

```
[=Leader*1.1:15]
```

That means: sell at most `max(matching tickets sold × 1.1, 15)`, and never more than this type's Quantity. <!-- claim: formula-max-capped-by-quantity -->

- `Leader` is matched as a case-insensitive substring of other ticket type names on the same event (not this type). Sold counts of all matches are added together. <!-- claim: formula-matches-other-types-by-substring -->
- Only confirmed tickets count as sold: paid, free and complimentary ones. A ticket held while its buyer pays doesn't release any until the payment is confirmed. <!-- claim: formula-counts-confirmed-only -->
- `1.1` is the multiplier. `:15` is an optional minimum to release even if nothing matching has sold yet. <!-- claim: formula-multiplier-and-minimum -->
- The formula is stripped from the description buyers see. <!-- claim: formula-stripped-from-description -->

Example: ticket types named `Leader` and `Follower`, with the follower description `[=Leader*1.1:15]` and quantity 80. Up to 15 follower tickets are available immediately; more are released as leader tickets sell, up to 80. <!-- claim: formula-leader-follower-example -->

If you have several follower types each with the same formula, each gets its own cap. <!-- claim: formula-separate-caps --> Put them in a ticket group if they should share a pool.

## Allowing people to pay in instalments

You can collect ticket payments as a fixed number of monthly Direct Debit instalments via GoCardless.

1. In your organisation settings under Payments, click **Set up GoCardless**, add an access token and webhook secret, then check **Enable Instalments**.
2. Set the webhook to send **billing request** events. Include **payments** as well if you also use Instant Bank Pay.
3. Edit the event and, under Integrations, set **GoCardless instalments** to the number of monthly payments (2–24). This field appears once instalments are enabled on the organisation. <!-- claim: instalment-count-field -->

At checkout, buyers see a **Pay in X instalments** button on GBP and EUR events. <!-- claim: instalments-gbp-eur-only --> They need a bank account in the event currency (a UK account for GBP, a Eurozone account for EUR). <!-- claim: instalments-bank-account-in-event-currency --> Note that Dandelion does not cancel orders if later instalments fail — you need to remove orders with unpaid instalments yourself. <!-- claim: instalment-failures-not-cancelled --> Tickets are emailed when the payment schedule is set up (i.e. straight away/not at the final instalment). <!-- claim: instalment-tickets-issued-at-schedule-setup --> You can refund collected instalments from the GoCardless dashboard. If a ticket paid this way is later resold, Dandelion emails you that a refund is required (see [Ticket resales](#ticket-resales)).

You can also enable an instalment payment method on your Stripe account, such as [Klarna](https://docs.stripe.com/payments/klarna) or [Clearpay/Afterpay](https://docs.stripe.com/payments/afterpay-clearpay). Customers will then be able to pay for the purchase in instalments at checkout, and receive tickets immediately.

Alternatively, you can create a secret ticket type with a quantity equal to the number of instalments and send a link to the attendee. (Make sure you check that they actually end up purchasing all the tickets of this ticket type!)

## Including sales taxes (VAT/MOMS)

First, [add a tax rate on Stripe](https://dashboard.stripe.com/tax-rates) (for the UK, VAT/20%/Inclusive; for Sweden, VAT/25%/Inclusive – leave Region blank to apply to all purchases). Then copy the tax rate ID, and enter it in your event settings under Integrations (or in your organisation settings under Everything else to apply to all events in the organisation).

## Sending payment receipts

To enable automated receipts for Stripe payments, toggle 'Successful payments' on in your [customer emails settings](https://dashboard.stripe.com/settings/emails).

When a free order includes a donation to Dandelion, Dandelion attaches its own donation receipt to the ticket email. <!-- claim: free-order-donation-receipt -->

## Taking payments with Open Collective

If your organisation has an [Open Collective](https://opencollective.com/) account, you can accept payments through it:

1. Go to the Payments tab in your organisation's settings, click **Set up Open Collective**, and enter your Open Collective organisation slug (e.g. if your Open Collective URL is `https://opencollective.com/mystica`, the slug is `mystica`)
2. Create an event on Open Collective under your organisation
3. Edit your Dandelion event and enter the Open Collective event slug under Integrations

Ticket buyers will then see a 'Pay with Open Collective' option at checkout. Dandelion only confirms the booking once Open Collective marks the contribution as paid. <!-- claim: opencollective-checkout-confirms-when-paid -->

## Taking payments with Mollie

If your organisation has a [Mollie](https://www.mollie.com/) account, you can accept payments through it:

1. Go to the Payments tab in your organisation's settings and click **Set up Mollie**
2. Paste your live API key from [Developers > API keys](https://my.mollie.com/dashboard/developers/api-keys) in the Mollie Dashboard
3. Enable the payment methods you want on your [website profile](https://my.mollie.com/dashboard/settings/profiles)

Ticket buyers will then see a **Pay with Mollie** button at checkout on fiat-currency events. <!-- claim: mollie-fiat-events --> They are sent to Mollie's hosted checkout (iDEAL, cards, Bancontact, and other methods you have enabled). <!-- claim: mollie-hosted-checkout --> Dandelion confirms the booking when Mollie marks the payment as paid. <!-- claim: mollie-confirms-when-paid -->

## Taking payments with PayPal

If your organisation has a [PayPal](https://www.paypal.com/) business account, you can accept payments through it:

1. Go to the Payments tab in your organisation's settings and click **Set up PayPal**
2. Create an app under [Apps & Credentials](https://developer.paypal.com/dashboard/applications/live) in the PayPal Developer Dashboard and paste the live client ID and secret

Ticket buyers will then see a **Pay with PayPal** button at checkout on fiat-currency events. <!-- claim: paypal-fiat-events --> They are sent to PayPal to approve the payment. <!-- claim: paypal-approve-on-paypal --> Dandelion captures the payment when they return to the event page, and also registers a webhook so the booking still completes if they do not come back. <!-- claim: paypal-capture-on-return-or-webhook -->

## Get email notifications of orders

Make sure the 'Send email notifications of orders' checkbox is checked in the first tab 'Basics' when creating/editing your event. <!-- claim: order-notification-emails -->

## Track how people discovered the event

Add `?via=` to the end of your event URL and you will see the result on the Orders page e.g. [https://dandelion.events/e123f?via=may-newsletter](https://dandelion.events/e123f?via=may-newsletter) <!-- claim: via-shown-on-orders -->

To see who referred each order, give each person a link with `?ref=` and their Dandelion username, e.g. `https://dandelion.events/e123f?ref=nicole` for the person whose profile is `dandelion.events/u/nicole`. Their name is shown beside the orders made through it on the Orders page. <!-- claim: ref-shown-on-orders --> Orders they make for themselves aren't counted. <!-- claim: ref-not-own-orders -->

For an organisation, use `o/` and the last part of its Dandelion address, e.g. `https://dandelion.events/e123f?ref=o/acme` for `dandelion.events/o/acme`. Its name is shown beside the orders in the same way. <!-- claim: ref-organisation --> You can filter your organisation's Orders page by who referred the orders, whether people or organisations. <!-- claim: ref-filter -->

## Checking people in

Click the event dropdown and go to the Tickets page for the event. There you can find a check-in toggle for each ticket.

You can also access a check-in scanner by clicking the event dropdown and selecting 'Check-in scanner'. The scanner works well on mobile.

There you can also find a link you can share with assistants which allows them to check people in, without assistants gaining full admin access to the event. <!-- claim: check-in-link-for-assistants -->

## Adding event facilitators

Go to your event (the main page, not the settings page), click the plus icon next to Facilitators and search for the desired facilitator by name.

A facilitator becomes an event admin of that event: they can edit it, handle tickets and orders, check people in, and email attendees. They do not get organisation-wide access. <!-- claim: facilitator-no-organisation-access --> See [Roles and privileges](/docs/organisations#roles-and-privileges) for the full comparison.

Once a facilitator has received feedback on an event, they appear on the [Facilitators](/facilitators) page. <!-- claim: facilitators-page-after-feedback -->

## Showing a different image on the event page

An image that suits the event page, like a wide, short banner, may not suit listings and carousels, which show it much smaller.

To show a different image on the event page, click **Show an alternative image on the event page** under the image field in the event form and upload one there. The event page then shows it in place of the event image, while listings, carousels, link previews and calendars keep showing the event image. <!-- claim: page-image-on-event-page --> A co-host's own image (under **Co-host settings**) still comes first on that co-host's view of the event page. <!-- claim: cohost-image-before-page-image -->

## Adding co-hosts

Go to your event (the main page, not the settings page), click the plus icon next to Hosted by and search for the desired organisation by name.

The host organisation can't also be a co-host. <!-- claim: host-cannot-be-cohost -->

Because admins and event managers of a co-host organisation become event admins and can see attendee emails, only admins and event managers of the host organisation can add co-hosts. <!-- claim: only-host-admins-add-cohosts --> They, and admins of the event's activity or local group, can remove them. <!-- claim: who-can-remove-cohosts --> Only admins and event managers of a co-host organisation can feature the event in that organisation's carousels. <!-- claim: cohost-carousel-feature -->

## Emailing attendees

- Click the event dropdown, select Mailer, and click New message.
- Once you've saved the message, you will have the option to send it.

You can also copy email addresses of attendees into your own email app from the Orders or Tickets pages.

## Recurring events/Events across several dates

You have two options here:

1. **Use a single event with multiple Ticket Groups:** Create a single event with the start date as the start date of the first event in the series and the end date as the end date of the last event in the series; then use Ticket Groups to list the different dates ([example here](/e/spiritofthelibertycap)).
<br /> 
<br /> 
Ticket groups are created on the Tickets tab when editing your event. To assign tickets to new ticket groups, save the event then return to the Tickets tab.

2. **Create multiple events under a single Activity:** Create an Activity under your Organisation (see the [Organisations](/docs/organisations) page for details on how to do this), and then create multiple events under this activity. Share the link to the Activity for people to view all available dates.

(If the events are the same/very similar, you can create the first event, then duplicate it for all the dates the event occurs by selecting 'Duplicate event' in the event dropdown of the initial event.) The duplicate starts locked, and says which event it's a duplicate of until you first save it. <!-- claim: duplicate-starts-locked --> It copies the event's settings and ticket types, but not its link to a gathering, its Open Collective or Facebook event, or a fee arrangement agreed with Dandelion. <!-- claim: duplicate-copies-settings -->

## Cancelling/deleting an event

Click the event dropdown and select **Cancel or delete event**. If the event has orders, email ticketholders first to let them know.

Choose **Cancel event** to keep the event's page up, saying it has been cancelled, with a message if you leave one, or **Delete event** to remove its page entirely. <!-- claim: cancel-or-delete-event -->

Either way, if the event has orders, **Attempt to refund all orders** refunds them; untick it if you have already refunded people (or don't intend to). <!-- claim: delete-event-refund-choice --> See [Refunds](#refunds) for refunding individual tickets or orders instead of deleting the event.

## Where did my secret/locked event go?

You can see all events under an organisation (including events marked secret or locked) by clicking the organisation dropdown and going to **Event stats**. <!-- claim: event-stats-all-events -->

Event stats and their CSV show up to a year of events at a time: if the end date is more than a year after the start date, or left blank, the list ends a year after the start date. <!-- claim: event-stats-one-year -->

Locked events are hidden from the public. Anyone who can view the event page (event admins) can still purchase tickets, so you can test checkout before unlocking. <!-- claim: locked-events-admins-can-buy -->

If your payment provider returns an error that means no one can buy tickets (an unverified account, say), Dandelion locks the event and emails the organisation's admins. <!-- claim: payment-error-locks-event --> The error also shows on the event page until you fix it with your provider and unlock the event.

An error caused by what one buyer entered, like a name or answer too long for the provider, fails only their purchase and doesn't lock the event. <!-- claim: buyer-error-does-not-lock-event -->

## Reminders

Dandelion can send event attendees a reminder email before the event starts. <!-- claim: reminder-before-event --> Set **Hours before the event to send the reminder email** in the event's Emails tab (default: 24). Leave blank to skip the reminder. <!-- claim: reminder-default-and-blank --> You can also customise the reminder subject and body in your organisation or event settings. <!-- claim: reminder-custom-subject-body -->

## Attendees cancelling free RSVPs

Attendees can cancel free orders, and free complimentary tickets you've added from the Tickets page, themselves: from the event page, and via the **Cancel your RSVP** link in their ticket and reminder emails. <!-- claim: attendees-cancel-free-rsvps --> They're emailed to confirm the cancellation, and anyone on the waitlist is told a place is available. <!-- claim: cancellation-emails-and-waitlist --> Paid orders and tickets can't be cancelled by attendees; see [Refunds](#refunds). <!-- claim: paid-orders-not-cancellable -->

## Booking limits

So no one can flood someone's inbox with tickets, each email address can be booked for up to 10 times an hour by anyone not signed in as it, across all events. <!-- claim: guest-bookings-limited-per-email --> Someone signed in to their own account, with its email confirmed, isn't limited. <!-- claim: own-bookings-not-limited --> If you're booking tickets for lots of people on one address, sign in as that account, or add them as complimentary tickets from the Tickets page.

Tickets you create from the Tickets page are emailed to the same address up to 10 times an hour: past that they're still created, and you can resend them later. <!-- claim: created-tickets-emailed-limit -->

## Feedback

Attendees receive an email with a request for feedback after the event ends. <!-- claim: feedback-request-after-event --> Set **Hours after the event to send the feedback request email** in the event's Emails tab (maximum: 720 hours, or 30 days). <!-- claim: feedback-request-max-30-days --> Leave blank to send when the event ends. <!-- claim: feedback-request-blank-at-end -->

You can resend these emails by going to the Orders page for your event and clicking 'Resend feedback email' next to an order. <!-- claim: resend-feedback-email -->

If someone won't be at the event (because they're ill, say), click **Don't send feedback email** in the Actions menu next to their ticket on the event's Tickets page, and they won't be sent the feedback request with everyone else. If they have another ticket for the event that isn't marked, they'll still get it. <!-- claim: skip-feedback-request -->

Alternatively, attendees can provide feedback by logging in to Dandelion, going to the event page and clicking 'Give feedback'. <!-- claim: attendees-give-feedback -->

## Event recordings

After a scheduled event has finished, you can sell or give access to a recording of it. The event stays tied to its original date; buyers see that they are getting access to a recording of that session. <!-- claim: recording-keeps-date -->

- **Save the event with a start and end time** and run it as usual.
- Once the event is **in the past**, edit it again: a **Recording** tab appears. <!-- claim: recording-tab-once-past --> Open it and add to **Extra info for order confirmation email**—usually the link to the recording (Vimeo, YouTube, etc.) and any password or viewing instructions. This content is included in the order confirmation email sent to people who book from that point on. <!-- claim: recording-extra-info-in-confirmation -->
- Optionally, further customise the **Order confirmation email for the recording of the event** in the **Emails** tab.

Recordings are distinct from **evergreen/on-demand** events, which never had a fixed date (see below).

## Evergreen (on-demand) events

Evergreen events are for selling access to something that has **no fixed start time, end time, or location**—for example an on-demand course or pre-recorded content.

- When creating or editing an event, use the link **Mark as evergreen/on-demand, with no dates or location** on the **Basics** tab. That reveals the evergreen option; once enabled, date, time, and location fields are hidden.
- Enter the link to the video/course etc on the **Description and confirmation** tab under **Extra info for order confirmation email** (similar to where you'd enter a Zoom link for a live, online event). 
- In your organisation's events listing and its Featured carousel, evergreen events show first, without a date: the grid and the carousel mark them **On-demand**. <!-- claim: evergreen-first-without-date -->
- **Reminder emails** and **automated feedback request** emails are not sent for evergreen events. <!-- claim: evergreen-no-reminders-or-feedback --> You can still use the Mailer to email attendees manually.
- **PDF tickets** are not issued, and the order confirmation refers to access as a **link** rather than tickets. <!-- claim: evergreen-no-pdf-link -->

Evergreen events are different from **recordings of dated live events** (see above): recordings keep the original event date for context.

## Displaying feedback publicly

Click the dropdown for your event (/activity/local group/organisation), and select Feedback.

- **If someone allows their written answers to be quoted publicly** and the form has a single question, an extract is suggested for 5-star feedback (AI picks one or two sentences, or nothing if the answer is not suitable to quote). You can edit it in the box, or click **Show an extract** if none has appeared yet. <!-- claim: public-extract-suggested -->
- **If a piece of feedback has no extract control,** it means the person that submitted the feedback doesn't want it shown publicly. <!-- claim: no-extract-control-not-public -->
- **On public pages,** feedback opens with the average rating and how many ratings each star level got, then lists every rating, newest first, with its public extract. <!-- claim: public-feedback-summary --> Your reply shows under ratings that have a public extract. <!-- claim: public-feedback-reply-needs-extract -->
- **If you delete a piece of feedback,** it disappears from admin lists. <!-- claim: deleted-feedback-hidden-from-admin --> On public pages it stays listed as Removed, with the reviewer's name and date. <!-- claim: deleted-feedback-removed-on-public-pages -->

## Discount codes

To create a discount code, click the dropdown for your event (or organisation, activity or local group if you want the discount code to apply across several events), and select 'Discount codes'.

## Waitlists

If your event sells out, a waitlist will be activated automatically. <!-- claim: waitlist-on-sell-out --> You can view people on the waitlist by selecting Waitlist in the event dropdown.

If **Send email notifications of orders and waitlist registrations** is turned on, event facilitators are emailed when someone joins the waitlist. <!-- claim: waitlist-facilitators-emailed -->

Dandelion automatically emails people on your waitlist if tickets become available again (either by you releasing more tickets, cancelling existing orders, or someone marking a ticket for resale with resales enabled). <!-- claim: waitlist-emailed-when-tickets-available -->

You can email your waitlist via Dandelion by going to Mailer in the event dropdown, creating a new message and selecting the waitlist under the To field. <!-- claim: mailer-to-waitlist --> Alternatively, you can simply copy and paste the email addresses from the waitlist page into your own email app.

### Waitlists for individual ticket types

This is optional and separate from the event-wide waitlist above.

When **Waitlists for ticket types** is turned on (under **Everything else** while editing your event), people can join a waitlist for each ticket type once that ticket type is sold out, as long as sales for that ticket type are still open (for example its per-ticket-type sales deadline has not passed, and the event is not treating sales as closed). <!-- claim: ticket-type-waitlists -->

On the booking form, sold-out ticket types show a **Join waitlist** action for that row. <!-- claim: ticket-type-waitlist-join-button -->

If **Send email notifications of orders and waitlist registrations** is turned on, event facilitators are emailed when someone joins a ticket type waitlist. <!-- claim: ticket-type-waitlist-facilitators-emailed -->

Dandelion automatically emails people on a ticket type waitlist if tickets for that ticket type become available again. <!-- claim: ticket-type-waitlist-emailed -->

To see who joined: choose **Ticket type waitlists** in the event dropdown (the item appears once at least one person has joined). <!-- claim: ticket-type-waitlists-menu-item --> From there you can filter by ticket type and copy email addresses for outreach.

You can also email ticket type waitlists via Dandelion by going to Mailer in the event dropdown, creating a new message and selecting **Ticket type waitlists** (everyone waiting on any ticket type) or a specific ticket type waitlist under the To field. <!-- claim: mailer-to-ticket-type-waitlists -->

## Fees and payouts

Dandelion does not take any money from ticket sales. Your chosen payment processor, however, likely charges a fee. Read more on:

- [Stripe fees](https://stripe.com/gb/pricing) and [Stripe payout times](https://support.stripe.com/questions/common-questions-about-payout-schedules?locale=en-GB) (You may be able to [change from weekly to daily payouts in your Stripe dashboard](https://dashboard.stripe.com/settings/payouts))
- [GoCardless fees](https://gocardless.com/pricing/)
- [Mollie fees](https://www.mollie.com/pricing)
- [PayPal fees](https://www.paypal.com/uk/business/paypal-business-fees)
- [Open Collective fees](https://opencollective.com/)

If you take payments with Stripe, go to **Stripe report** in an event's dropdown to see what Stripe took for it: charges, refunds (including those made in Stripe's dashboard), Stripe's fees and what reached your account. It's fetched from Stripe when you load the page, in the currency your Stripe account pays out in.

Alternatively, you can accept completely fee-free crypto payments via Gnosis, Celo or Base. Go to the Payments tab in your organisation's settings, click **Set up Crypto**, and enter an Ethereum-compatible wallet address.
Copy it straight from your wallet: a mixed-case address carries a checksum, and Dandelion won't save one whose checksum doesn't match, as that usually means a character was mistyped. <!-- claim: evm-address-checksum -->

## Donations and the suggested contribution

Dandelion takes nothing from your ticket sales and charges no fees. It runs as a gift economy instead, on what people choose to give.

By default, donations at checkout go to Dandelion. <!-- claim: checkout-donations-default-to-dandelion --> That's how Dandelion is mostly funded.

If you'd like donations at checkout to go to **your organisation** instead, we ask your organisation to contribute 1% of its ticket sales to Dandelion, to make up for the donations Dandelion no longer receives. You pay it yourself: click your organisation's dropdown and select **Contribute**. Dandelion never takes it out of your ticket sales. <!-- claim: contribution-never-from-ticket-sales -->

It's a running total across all your events, not a one-off payment or a monthly fee. Every ticket sale adds 1% of its price to it. The Contribute page shows how much your events have added up to, how much you've contributed and what's left. <!-- claim: contribution-running-total -->

While you're keeping up with it (you've contributed at least 90% of it, with no more than £100 outstanding), checkout donations go to your organisation, and the settings on an event's **Donations** tab (the suggested and minimum donation, and the text beside them) take effect. As you sell more tickets you can fall behind again, and checkout donations then go back to Dandelion until you catch up. <!-- claim: contribution-keeping-up -->

The easiest way to stay caught up is to **enable auto top-up** on the Contribute page. Dandelion then tops you up to 100% whenever you fall behind, and checkout donations always go to your organisation. <!-- claim: contribution-auto-top-up -->

### Which checkouts have a donation box

- **While donations go to Dandelion:** events with paid tickets or a suggested donation. <!-- claim: checkout-donations-to-dandelion -->
- **While they go to your organisation:** only events where you've set a suggested donation on the **Donations** tab. <!-- claim: checkout-donation-box-when-suggested -->

An event with a single free ticket type books in one click, with no donation box. To show one, check **Always show the full ticket form** under **Appearance**. <!-- claim: single-free-ticket-no-donation-box -->

## Sending confirmation to other ticketholders

By default, only the person who placed the order receives the order confirmation email. Under **Everything else** when editing an event, you can enable **Send order confirmation to other ticketholders**. When that is on, entering a ticketholder email on the order confirmation page (or via Edit ticketholders) also emails that person the order confirmation. <!-- claim: ticketholder-confirmation-setting -->

## Transferring tickets

**Event attendees:** Log in to Dandelion, go to the event page, click 'Edit ticketholders' and enter the name and email address of the person you gifted/sold your ticket to, then click **Save**.

The original ticket PDF will still work, so you can simply forward it to the new ticketholder. <!-- claim: ticket-pdf-works-after-transfer --> If the event has **Send order confirmation to other ticketholders** enabled, they will also receive the order confirmation automatically. Otherwise, if it's important that the PDF is reissued under the new name, you can get in touch with the event organiser and ask them to 'Resend single ticket' following the instructions below.

**Event organisers that have received a request to transfer a ticket:** Click the event dropdown, go to the Tickets page, and select 'Change name or email' in the Actions menu for the ticket(s).

Changing a ticket's name or email, by either of these ways, keeps its price: the one it was booked at, and any you've set on the Tickets page since, even if its ticket type's price has changed. <!-- claim: transfer-keeps-ticket-price -->

If you want to resend the ticket PDF to the new email address, after entering the new email, select 'Resend single ticket' in the Actions menu.

## Refunds

Refunds for Stripe, GoCardless, Mollie, and PayPal payments can be issued from the event's Tickets or Orders pages. The money goes back to the original payment method. <!-- claim: refunds-to-original-method -->

1. Click the event dropdown and go to **Tickets** or **Orders**.
2. Open **Actions** next to the ticket or order.
3. Choose:
   - **Remove and refund ticket** — refunds that ticket's price and removes it. The rest of the order stays in place. <!-- claim: refund-ticket-own-price -->
   - **Remove and refund order** — refunds the whole payment (including any donation on the order) and removes the order. <!-- claim: refund-order-whole-payment --> For Stripe payments, if some of it has been refunded already (by refunding its tickets one by one, or in Stripe's dashboard), only what's left is refunded, and if nothing is left the order is just removed. <!-- claim: refund-order-only-whats-left -->
   - **Remove ticket** / **Remove order** — removes without refunding. <!-- claim: remove-without-refund --> Use this if you already refunded via Stripe, GoCardless, Mollie, or PayPal, or the payment was not taken through those processors.

The refund options only appear for Stripe, GoCardless, Mollie, and PayPal payments. For Open Collective, crypto, complimentary, or cash tickets, remove the ticket or order here and refund via that platform if needed. <!-- claim: refund-options-only-for-providers --> You'll be asked to confirm.

The attendee is emailed a confirmation when the refund succeeds. <!-- claim: refund-confirmation-email --> If a refund fails, you'll get an email with the error. <!-- claim: refund-failure-email --> You can retry from your [Stripe](https://dashboard.stripe.com/refunds), [GoCardless](https://manage.gocardless.com/), [Mollie](https://my.mollie.com/dashboard/payments), or [PayPal](https://www.paypal.com/activity) dashboard.

GoCardless instalment payments should be refunded from the GoCardless dashboard (see [Allowing people to pay in instalments](#allowing-people-to-pay-in-instalments)).

An unpaid order expires after an hour, which frees its places and gives back its use of any discount code. If the payment arrives later, the order is restored and the tickets are sent. <!-- claim: late-payment-restores-order --> But if its discount code has since been used up or deleted, the payment is refunded instead, and the attendee and your organisation's admins are emailed to say why. <!-- claim: late-payment-refunded --> If the payment can't be refunded automatically (as with crypto, Open Collective and GoCardless instalments, or if the refund fails), the order is restored anyway, and the admins are emailed so they can decide whether to keep it. <!-- claim: late-payment-not-refundable -->

If a payment was made but its order wasn't completed, you can restore an expired order yourself: go to **Orders**, show the deleted ones, and choose **Actions** > **Restore and complete**, which sends the tickets even if its discount code has been used up. <!-- claim: admin-restores-expired-order --> You can't do this while a late payment for the order is being processed, or once it has been refunded: the list shows which. <!-- claim: restore-not-during-refund --> If processing a late payment was interrupted, you can restore the order after 15 minutes, but check with your payment provider first that the payment wasn't refunded. <!-- claim: restore-interrupted-payment --> If the list says a late payment may have been refunded, as it can for orders from December 2026, you can't restore the order: check with your payment provider what became of the payment. <!-- claim: restore-not-if-maybe-refunded -->

Attendees cannot refund themselves. <!-- claim: attendees-cannot-refund --> They need to contact you, or [resell the ticket](#ticket-resales) if you have enabled resales.

## Ticket resales

The ticket resale feature allows event attendees to resell their tickets through the event page. (Technically, what happens is that the original ticket is refunded, and a new ticket is issued to the new buyer.)

Check 'enable resales' under 'Everything else' when editing an event to enable resales. <!-- claim: resales-are-enabled-per-event -->

Attendees mark a ticket for resale by logging in to Dandelion, visiting the event page and selecting 'Mark for resale' next to a ticket. They can do this at any time, whether or not the event is sold out. <!-- claim: resale-at-any-time -->

A ticket marked for resale frees its place: in its ticket type, in its ticket group if it has one, and in the event's capacity (see [Ticket places and capacity](#ticket-places-and-capacity)). <!-- claim: resale-frees-place --> Anyone can then buy that place, including with a different ticket type (a concession ticket can take the place of a standard one when the event as a whole is full). <!-- claim: resale-any-ticket-type --> If the event was sold out, people on your waitlist are emailed that tickets are available again. <!-- claim: resale-emails-waitlist -->

The ticket is resold when a purchase would otherwise take its ticket type, its ticket group or the event past its limit. <!-- claim: resold-past-limit --> Then:

- the original ticket is removed and its price refunded <!-- claim: resold-ticket-refunded -->
- the original ticketholder is emailed that their ticket was resold <!-- claim: resale-emails-ticketholder -->
- the event's facilitators (see [Adding event facilitators](#adding-event-facilitators)) are emailed about the resale <!-- claim: resale-emails-facilitators -->
- the new buyer gets their ticket as with any purchase

If several tickets are on resale, the one that has been on resale longest is resold first. <!-- claim: resale-oldest-first --> A ticket that takes more than one place (see [Ticket places and capacity](#ticket-places-and-capacity)) resells as many tickets on resale as it needs places. <!-- claim: resale-of-several-places --> While the ticket type, group and event still have places left, a purchase just takes one of those, and tickets on resale stay on resale. <!-- claim: resale-only-when-full -->

Only the price paid for the ticket is refunded (less any percentage discount), not other tickets in the same order or a donation. <!-- claim: resale-refunds-own-price --> If Dandelion can't refund the ticket automatically (for example if the payment provider is unavailable), the ticket is still resold, and the event's contacts and Dandelion admins are emailed to refund the original ticketholder themselves. <!-- claim: resale-refund-fails --> The new buyer pays the ticket's current price, which may be different.

Until a ticket is resold, its holder can take it off resale by selecting 'Remove from resale'. <!-- claim: resale-can-be-removed --> They can't while someone else is partway through buying its place, as the place is held for them until they pay or their order lapses. <!-- claim: resale-held-for-buyer -->

If you turn resales off, tickets on resale are taken off resale and their holders keep them, unless someone is already buying their places. <!-- claim: resales-off-returns-tickets --> Those tickets are resold when the purchase is paid for, or taken off resale if it isn't. <!-- claim: resales-off-while-held -->

If the original ticket was paid by GoCardless instalments (or another method Dandelion cannot refund automatically), the event's creator, coordinator, revenue sharer and facilitators, and Dandelion admins, are emailed that a refund is required, and the original ticketholder is told the organiser will process the refund (not that they will receive one automatically). <!-- claim: resale-instalments-refunded-by-hand --> Refund collected instalments and cancel the remaining schedule from the GoCardless dashboard.

The same happens if the original ticket was bought in an order that used credit or a fixed discount. <!-- claim: resale-credit-refunded-by-hand --> These come off the order as a whole, so the ticket's price can be more than was paid for it. The email says what the order paid in all, so you can refund the ticketholder their share. <!-- claim: resale-credit-email-says-order-total -->

## Gating events with an application form

You can make it so people must first be accepted to an Activity before being able to purchase tickets to events in the activity.

Click your organisation dropdown and select 'Activities' then 'Create an activity'. Under 'Access', select 'People must apply to join' and enter some application questions (answers in textboxes).

Edit your event(s) and assign them to this new activity. Now, people will have to apply and be accepted to the activity before they can purchase tickets to the event(s). This is enforced when tickets are bought, not only on the event page. <!-- claim: application-gates-purchase -->

You'll be notified via email when people apply. <!-- claim: activity-application-emails-organisers -->

An activity's applications show the location and gender each person gave on the application form. <!-- claim: activity-application-given-details --> Where they gave none, their account's are shown only if its privacy settings let you see them. <!-- claim: activity-application-account-privacy --> Their map shows the area of the location each person gave, or if they gave none, of their account's location if it's public. <!-- claim: activity-application-map -->

## Event boosts

Dandelion has a 'boosted event' slot at the top of the event listings. <!-- claim: boosted-slot --> If you'd like your event to show there, you can boost your event from the **Boosts** page in the event admin menu.

- Boosts are bought in whole-hour blocks. <!-- claim: boost-whole-hours -->
- You choose a start time, a number of hours, and an amount per hour.
- Overlapping boosts for the same event stack together. <!-- claim: boosts-stack -->

An event's share of the boost pool corresponds to the probability of the event being shown in the boost slot at the top of the unfiltered public events listing (the probability can be higher for filtered listings where the number of relevant events is smaller). <!-- claim: boost-pool-share -->

For example, if during one hour:

'Breathwork Journey' tagged 'breathwork' is boosted for £2<br />
'Day Rave' tagged 'rave' is boosted for £8

Then the probability that 'Breathwork Journey' will be shown in the boosted slot when someone views the unfiltered public events listing is 2/(2+8) = 20%. <!-- claim: boost-example-unfiltered -->

The probability that 'Breathwork Journey' will be shown in the boosted slot when someone views the public events listings, filtered for the tag 'breathwork' is 100% (as it's the only boosted event that matches the filters). <!-- claim: boost-example-filtered -->

Likewise, the probability that 'Day Rave' will be shown in the boosted slot when someone views the public events listings, filtered for the tag 'rave' is 100%. <!-- claim: boost-example-filtered-rave -->

## Using automated revenue sharing

Dandelion has a unique revenue sharing feature allowing organisations to share ticket revenue with their facilitators at the time of purchase. Please [contact us](mailto:contact@dandelion.events) if you'd like to try it.

## What's the difference between an 'abundant' and 'standard' ticket?

Typically, nothing. Some organisations list the same ticket at different prices simply to give those who can afford to contribute more, an opportunity to do so.

## Embedding event listings

Embed an [iframe](https://www.techtarget.com/whatis/definition/IFrame-Inline-Frame) like this, replacing `the-psychedelic-society` with your organisation's slug:

```html
<iframe style="overflow: scroll; border: 0; width:100%; height: 100vh;" class="dandelion-auto-height"  src="https://dandelion.events/o/the-psychedelic-society/events?minimal=1"></iframe>
```

You can also experiment with the parameters `hide_featured_title`, `no_search`, `no_view_options`, `no_listings` and `first_carousel_only` e.g. `?minimal=1&hide_featured_title=1&no_search=1&no_view_options=1&no_listings=1&first_carousel_only=1` <!-- claim: embed-listing-params -->

To show past events with a [recording](#event-recordings), most recent first, add `recordings=1` (and `search=1` to leave out the carousels, `display=grid` for a grid) e.g. `?minimal=1&recordings=1&search=1&no_search=1&no_view_options=1&display=grid`. <!-- claim: embed-recordings-param --> `past=1` shows all past events. <!-- claim: embed-past-param -->

Put this in your head to set the iframe to the correct height:

```html
<script src="//code.jquery.com/jquery-latest.js"></script>
<script src="https://cdn.jsdelivr.net/npm/iframe-resizer@4.4.5/js/iframeResizer.min.js"></script>
<script>
  $(function () {
    $('.dandelion-auto-height').iFrameResize({log: true, checkOrigin: false, heightCalculationMethod : 'taggedElement'})
  })
</script>
```

## Embedding event pages and ticket forms

Embed an iframe like this, replacing `https://dandelion.events/e/my-event` with your event URL:

```html
<iframe style="overflow: scroll; border: 0; width:100%; height: 100vh" class="dandelion-auto-height" src="https://dandelion.events/e/my-event"></iframe>
```

Add the `ticket_form_only` query parameter to limit the embed to the ticket form: <!-- claim: embed-ticket-form-only -->

```html
<iframe style="overflow: scroll; border: 0; width:100%; height: 100vh" class="dandelion-auto-height" src="https://dandelion.events/e/my-event?ticket_form_only=1"></iframe>
```

Use the code in the second half of the previous section to set the iframe to the correct height.
