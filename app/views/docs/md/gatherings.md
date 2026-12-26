<p class="lead">Dandelion Gatherings are highly co-created gatherings typically lasting between 2 days – 2 weeks, for 20 – 200 people.</p>

This feature was originally developed to support camps at European Burning Man events Nowhere and the Borderland, and has since been used for several standalone microburns, along with online-only unconferences.

## Creating a gathering

Check out the video below, which does assume you have a [Stripe](https://stripe.com/) account.

<div class="raw-html-embed"><video src="/videos/how_to_create_a_gathering.mp4" poster="/videos/how_to_create_a_gathering.jpg" controls preload="none" playsinline class="w-100 rounded mb-3" title="How to create a gathering on Dandelion"></video></div>

> Dandelion Gatherings are highly co-created gatherings typically lasting between 2 days and 2 weeks, for 20 to 200 people.
>
> This feature was originally developed to support camps at European Burning Man events, and has since been used for several standalone microburns, along with online-only unconferences.
>
> Click 'Create a gathering' to get started.
>
> Enter the name of the gathering.
>
> Choose from three access modes: Anyone with the link can join, People must apply to join, and Invitation-only. <!-- claim: video-access-modes -->
>
> Let's go with 'People must apply to join'.
>
> We can then set the questions for the application form. <!-- claim: video-application-questions -->
>
> Let's also enable supporters, and set a magic number. When an application gets this many proposers plus supporters, with at least one proposer, it will be automatically accepted. <!-- claim: video-magic-number -->
>
> Under the Payments tab, we'll enter our Stripe API keys so we can accept payments.
>
> OK, that'll do for now. We go to the final tab and click 'Create gathering'.
>
> Under 'Members', we can see the current list of members.
>
> Under 'Applications', we can see outstanding applications and the application link. Let's preview the application form.
>
> This is what we see once someone has applied. We can click Propose to act as a proposer for this application. <!-- claim: video-propose -->
>
> In the 'Choose and Pay' section, let's add a low income tier.
>
> Provide the tier name, capacity and cost.
>
> After adding Standard and Higher income tiers also, it will look like this.
>
> If we then click to join the Standard tier, we see a request for payment. <!-- claim: video-join-tier-payment -->
>
> OK, now let's create a Timetable.
>
> We create some time slots and spaces. Rows are for time slots, and columns are for spaces.
>
> Next let's propose an activity.
>
> Schedule the activity by dragging it onto the timetable. <!-- claim: video-schedule-activity -->
>
> Finally, let's create a Rota.
>
> We'll create some time slots and roles. Rows are for time slots, and columns are for roles.
>
> Click a hand to sign up to a shift. <!-- claim: video-shift-signup -->
>
> That completes the brief tour of Dandelion's Gatherings feature. Happy co-creating!

## Gathering or Event?

| Gatherings | Events |
| --- | --- |
| Highly participatory/co-created/horizontal, without much sense of hierarchy | Typically have one or more facilitators/hosts that are clearly leading the event |
| Request contributions towards costs | Sell tickets |
| Can create Teams to discuss different aspects of the gathering | Have a single discussion box |

It can also work to use both: you can sell tickets to an Event, and choose to automatically add anyone that buys a ticket to one of your Gatherings. <!-- claim: ticket-buyers-join-gathering -->

As the gathering's admins can see its members' email addresses, linking an event to a gathering is only for admins of the gathering who can also see the event's attendee emails: admins and event managers of the event's organisation or a cohost, or any event admin once **Allow all event admins to view attendee emails** is on. <!-- claim: link-gathering-email-viewers --> Ticket buyers added this way don't follow the gathering's other members, and the members don't follow them, so joining shows neither the other's 'People I follow' details. <!-- claim: ticket-buyers-dont-follow-members -->

## Gathering access

You can choose from three access modes: Anyone with the link can join, People must apply to join, and Invitation-only. <!-- claim: access-modes --> If you select People must apply to join, you will be able to define the questions people are asked on the application form. <!-- claim: application-questions -->

## Members

Filters on the members list combine: only members matching all of them are shown. <!-- claim: member-filters --> You can filter by gender, payment, shifts, teams and chosen options, and to admins.

A gathering always keeps at least one admin: its only admin can't leave the gathering, be unadmined or be removed until someone else has been made an admin. <!-- claim: only-admin-stays --> Nor can they delete their account while they're the only admin of any gathering: they'll need to make someone else an admin of it, or delete it, first. <!-- claim: only-admin-keeps-account --> Two admins leaving, unadmining or removing each other at the same time can't both go. <!-- claim: admins-going-at-once -->

Being in a gathering doesn't share your phone number, dietary requirements or location beyond what your profile's privacy settings already show. <!-- claim: nothing-shared-by-joining -->

When a member adds someone by email, Dandelion emails that person who added them and to which gathering, without the gathering's own welcome email. <!-- claim: added-members-get-fixed-email --> The welcome message is shown on the gathering's page once they sign in, until they choose what they share. <!-- claim: welcome-message-on-page --> People who applied or joined themselves get the welcome email, if they've confirmed their email address. <!-- claim: welcome-email-to-confirmed -->

By default your profile shows your email, phone number and location to the people you follow, and members who were let in to a gathering follow each other automatically, so they can see each other's. Someone is let in when the gathering's members or an admin accept their application, or when another member adds them, though then they follow no one themselves unless they had applied. <!-- claim: let-in-members-follow --> Anyone who joins with the link, by buying a ticket or by applying where the magic number is 0 follows no one and is followed by no one, so joining that way shows no one's. <!-- claim: open-joiners-dont-follow -->

Each member chooses, under **What you share** beside the gathering's page, whether to share their phone number, dietary requirements and location with the gathering's admins or with everyone in it, and only they can change it. <!-- claim: members-choose-sharing --> A rota's CSV shows a member's phone number, the dietary requirements view their dietary requirements, and the members map their area, to those they share it with or whom their profile shows it to. <!-- claim: sharing-applies --> Until they've chosen, the gathering's page asks them to. <!-- claim: sharing-asked -->

## Applications

Applications can be seen and voted on by all existing members. <!-- claim: members-see-and-vote --> You can choose to have just one vote type, Proposers, or two, Proposers and Supporters. <!-- claim: vote-types -->

The 'magic number' is the number of proposers + supporters required for an application to be accepted. (Applications need at least one proposer to pass, unless the magic number is 0: then an application is accepted as soon as it's made.) <!-- claim: magic-number --> The magic number can be specified in the gathering settings, or you can choose to allow all members of the gathering to suggest a magic number, and use the median. <!-- claim: median-magic-number -->

## Features

There are 6 optional features of gatherings that can be enabled or disabled according to your needs: <!-- claim: optional-features -->

- **Choose & Pay**: Allow people to select and pay for core costs, accommodation and transport
- **Teams**: Create Slack/Facebook-like channels to organise different aspects of the gathering
- **Timetables**: Co-create unconference-style timetables of workshops and activities
- **Shifts**: Allow people to sign up for shifts, for example cooking, washing or community care
- **Inventory**: Allow people to list useful items and take responsibility for bringing them
- **Budget**: Show a live and transparent budget of the gathering's finances

## Copying a gathering's structure

If you're running a gathering similar to a previous one, you can copy the structure from the previous gathering into the new one, saving you from having to recreate everything from scratch.

To copy a gathering's structure, navigate to the old gathering and click Copy. You'll then be asked to select the gathering you want to copy to.

The following elements are copied:

- **Timetables**: including all time slots and spaces (but not scheduled activities) <!-- claim: copy-timetables -->
- **Rotas**: including all time slots and roles (but not shift signups) <!-- claim: copy-rotas -->
- **Options**: including name, description, capacity, cost and other settings <!-- claim: copy-options -->

Members, payments, activities and shift signups are not copied — only the structure is transferred. <!-- claim: copy-not-members -->