# One account per sign-in method

Someone who signs in with Google and later uses email, even with the same address, gets two separate accounts. We chose this for the MVP because linking accounts automatically in Cognito is fiddly and can't match people who use Apple's Hide My Email. The sign-in screen shows the last method used to prevent mix-ups.

## Consequences

Merging two accounts later will be hard, because each will already own items.
