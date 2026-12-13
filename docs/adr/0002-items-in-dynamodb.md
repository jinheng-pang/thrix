# Items are kept in DynamoDB, not Postgres

The original plan was Aurora Serverless Postgres, for partner reports and map searches. The MVP has neither, and Aurora would cost about $73 a month in Sydney even when idle, so items go in DynamoDB, which costs almost nothing at our size. We also considered Aurora DSQL (about $0, with SQL but no map add-on) and Aurora that pauses when idle (15 to 30+ seconds to wake up).

## Consequences

Search, filters and reports will be harder to build, and the map will probably mean moving the items to another database.
