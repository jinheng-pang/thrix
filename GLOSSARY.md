# Thrix

Thrix is an app for logging thrift finds.

## Language

**Account**:
One person's identity in Thrix, tied to the one **sign-in method** that created it. The same person using a second method gets a second, separate account.
_Avoid_: User, profile

**Sign-in method**:
A way to get into an **account**: Apple, Google or email.
_Avoid_: Provider, login

**Item**:
One garment that someone has logged, with a **main photo**, optional extra photos and notes.
_Avoid_: Find, piece, product, log

**Main photo**:
The photo an **item** was logged with, which stands for it in the **collection**.
_Avoid_: Cover, thumbnail

**Collection**:
All the **items** in one **account**, newest first.
_Avoid_: Home, album, closet, library
