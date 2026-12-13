# Thrix

Thrix is an app for logging thrift finds.

## Language

**Account**:
One person's identity in Thrix, tied to the one **sign-in method** that created it. The same person using a second method gets a second, separate account.
_Avoid_: User, profile

**Sign-in method**:
A way to get into an **account**: Apple, Google or email.
_Avoid_: Provider, login

**Garment**:
Anything worn or carried, such as clothes, shoes, a bag, a hat or jewellery. A pair counts as one.
_Avoid_: Clothing, piece, product

**Item**:
One **garment** that someone has logged, with a **main photo**, optional **extra photos** and notes.
_Avoid_: Find, piece, product, log

**Main photo**:
The photo an **item** was logged with, which stands for it in the **collection**.
_Avoid_: Cover, thumbnail

**Extra photo**:
Another photo of an **item**, such as its back, label or a flaw. Never **prettified**.
_Avoid_: Secondary photo, attachment

**Photo check**:
The check that a photo is good enough to log, made once for each photo. A **main photo** must show one whole **garment** as its clear subject, though other clothes may show around it; an **extra photo** only has to be clear.
_Avoid_: Validation, scan

**Prettify**:
To have AI clean up the background and light of a **main photo** while leaving the garment itself unchanged. The result is the **prettified photo**.
_Avoid_: Enhance, clean up, edit (which means changing an **item**)

**Original**:
The **main photo** before it was **prettified**, always kept alongside any **prettified photo**.
_Avoid_: Raw, source, before

**Prettify cap**:
The most **prettified photos** allowed in a set time, for one **account** or for all of Thrix.
_Avoid_: Limit, quota, credits

**Daily cap**:
The most **items** one **account** can log in a day. A **batch** that would go over it isn't saved.
_Avoid_: Limit, quota

**Collection**:
All the **items** in one **account**, newest first.
_Avoid_: Home, album, closet, library

**Phone copy**:
The **collection** as last fetched, kept on the phone with a small copy of each **main photo**, so it shows straight away and offline. Wiped when the **account** signs out or its session runs out.
_Avoid_: Cache, offline store, local database

**Batch**:
The **items** logged together in one go, each starting from one picked or taken photo.
_Avoid_: Haul (a shopping trip, which comes later), upload, set

**Date logged**:
When an **item**'s **batch** was first saved, the same for every item in it. It never changes, even when the item is edited.
_Avoid_: Created, uploaded, added
