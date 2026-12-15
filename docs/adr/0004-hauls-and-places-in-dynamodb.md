# Hauls and places stay in DynamoDB

ADR 0002 expected the thrift map to mean moving items to another database. It doesn't: the phase 2 map only shows an account's own places, which is a lookup by account, with no searching by area. So hauls go in the same Items table, in the account's partition, as `haul#…` rows with a name or a place, a haul date and an item count. Places go there too, as `place#…` rows with a haul count, written in the same transaction as the haul that is made at, moved to or from, or removed from them.

The count is kept on the haul so "N items" and "is this haul empty?" never need a scan. It changes in the same transaction as the items it counts, with a condition that it's still the value that was read, so a save, a move and a delete at the same moment can't leave a wrong count or an empty haul. Writes to a haul also need its place to be the one that was read, so an edit at the same moment can't leave a place with a wrong count.

## Consequences

A map that searches across accounts or by area (such as "shops near me") would still need another database or index. That isn't planned.

Every write that adds or removes items also writes their haul, and moving an item writes both hauls, so changes to one haul at the same moment take turns. That's fine for one person's phones.
