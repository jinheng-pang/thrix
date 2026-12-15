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
_Avoid_: Enhance, clean up, edit (which means changing an **item** or a **haul**)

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
All the **items** in one **account**, shown as items (newest **haul date** first) or as **hauls**.
_Avoid_: Home, album, closet, library

**Phone copy**:
The **collection** as last fetched, with its **hauls** and their **places**, kept on the phone with a small copy of each **main photo**, so it shows straight away and offline. Wiped when the **account** signs out or its session runs out.
_Avoid_: Cache, offline store, local database

**Batch**:
The **items** logged together in one go, each starting from one picked or taken photo. One batch goes into one **haul**.
_Avoid_: Haul (where they came from), upload, set

**Haul**:
The **items** got on one day from one place, or from somewhere with only a name, such as "Vinted". Every **item** is in one haul, and one haul can get several **batches**. An item can be moved to another haul later. A haul with no items left is removed.
_Avoid_: Trip, shop, store, purchase

**Place**:
A shop or market that **hauls** are from, picked from Apple Maps or dropped as a pin, with a name, a spot on the map and an area such as "Camberwell". Picking the same Apple Maps shop again reuses it. A haul at a place takes its name. A place no haul uses is removed.
_Avoid_: Shop, store, location, venue

**Haul date**:
The day a **haul** was got, as a plain calendar day on the phone, with no time. Today unless they pick another day. Not the **date logged**.
_Avoid_: Purchase date, created

**Date logged**:
When an **item**'s **batch** was first saved, the same for every item in it. It never changes, even when the item is edited.
_Avoid_: Created, uploaded, added
