# The phone's copy of the collection is plain files, not SwiftData

The plan was SwiftData for the copy of the collection the phone keeps for offline browsing. But signing out, or a session running out, has to wipe that copy even while it's on screen, and deleting a SwiftData store's files while its container is open risks crashes and a broken store. So the copy is one JSON file of item details plus a JPEG per small main photo, in one folder that the existing wipe already empties. A read after a wipe just finds nothing.

Nothing stops a write from putting the folder back after a wipe, so everything that writes to the copy first checks the account is still signed in.

## Consequences

The whole list is read and written at once, which is fine for thousands of items but would need rethinking for far more, or for searching on the phone.

Hauls are kept in a second JSON file beside the items, written just before it. A copy without it, kept by a version from before hauls, counts as no copy and is fetched again. Places are kept the same way in a third file, written before the hauls, and a copy without it, or with a haul whose place is missing, is fetched again too.

Full-size photos, downloaded when an item is opened, are kept the same way in a second folder, under Caches, so iOS can clear them when it needs space. The same wipe empties it, and the same signed-in check comes before each write.
