# Thrix

A free iOS app for logging thrift finds. You photograph a garment, and the app can "Prettify" the photo: AI cleans up the background and light while keeping the garment itself unchanged.

The MVP is logging only; a thrift map comes later. Scope and all 8 screens are decided. In development: sign-in, the new item picker, the upload page, Prettify and item storage are built.

"Thrift" in older docs and on the design canvas is this project's former name.

## Where things live

**Notion: product decisions, scope and architecture.** Read with the Notion connector.

- [Thrix](https://app.notion.com/p/4235f5b9655280fd9a4deec2abb4546b): home page, status, the Prettify prompt
- [Logging feature: MVP scope & user journey](https://app.notion.com/p/4305f5b96552811e8fcdd3d7ae4503f9): what to build, item fields, what's in and out. Read before building a feature.
- [Architecture & Cost Map](https://app.notion.com/p/42c5f5b96552815f9b88fa83c0cedd9a): pipeline, tech choices and why, costs. Read before backend work.
- [Market research: AI image-edit models](https://app.notion.com/p/42b5f5b9655281a18802d75a9848d890)

Always keep these Notion pages up to date and clean. Keep the information as short, concise and straightforward as possible.

**Design canvas: every screen, the design bible and the logo.** Read before building any UI.

- https://claude.ai/artifact/6StE1UhzKpPFAw7T2jiZ5g#page-dcb81aee8d83
- `read_artifact` doesn't work on it. Use the claude-artifacts `list_files` and `read_file` tools with slug `2c1adb0a-d5e2-4985-9021-cfcbefb649b7`.
- Files are in `project/`:
  - `DesignBible.dc.html`: colours, type, spacing, components
  - Screens 1–8: `SignIn` (plus `SignInEmail`), `Collection`, `Camera` (the new item picker), `Upload`, `Item`, `Edit`, `Delete`, `Profile`
  - `LogoFinal.dc.html`: the locked logo. `Logo` to `Logo4` are earlier rounds.

**Local notes:** `~/.claude/ROBO/thrift-*.md` and `thrix-ui-review.md` (known UI gaps, such as missing loading and error states). Some are older than Notion; where they disagree, go with Notion.

## Core concepts

- **Item:** one garment, with a main photo, optional extra photos and notes. Each photo picked at the start becomes its own item, so several can be logged at once.
- **Photo check:** every photo is checked on the upload page. Save is blocked while any photo is invalid.
- **Prettify:** optional, one toggle for the whole batch, main photo only. The original is always kept. It runs in the background, and the app checks for the result when the list or item is opened (no push).

## Run it

`frontend/` (iOS app). `project.yml` is the source of truth and `Thrix.xcodeproj` is generated from it, so rerun this after adding files or changing settings:

```
cd frontend && xcodegen generate && open Thrix.xcodeproj
```

`backend/` (AWS):

```
cd backend && npm ci
npm run typecheck && npm test && npm run synth
```

`npm test` needs Docker Desktop running, for a local copy of DynamoDB.

`npm run deploy` creates real, billable AWS resources. Ask me before running it (see below).

## Testing: I test on my phone, you write the tests

- If I can try a feature on my phone, don't test it yourself in the simulator. Give me a short checklist of what to tap and what should happen, then wait for my results.
- You focus on unit and integration tests.

## DevOps and AWS: you do it, I do the console

For anything DevOps or AWS:

- You do the work: infrastructure code such as `backend/infra/`, CI/CD, scripts and CLI commands, and the checks (typecheck, tests, synth).
- I only do what has to be done in the AWS console or another website. Give me those one step at a time: what it's for in plain words, then the click path. Wait until I've done it.
- Ask me before running `npm run deploy` or anything else that creates or changes real AWS resources.

## Planned stack

- **App:** SwiftUI, iOS 17+, no third-party packages. The phone's offline copy of the collection is plain files, not SwiftData (`docs/adr/0003`). Sign-in uses Apple's `ASWebAuthenticationSession` with Cognito, not Amplify (it pulls in 30 packages and 3 GB).
- **Backend (AWS):** TypeScript Lambda functions with no web framework (API Gateway does the routing), deployed with CDK. Cognito, S3 (direct upload by presigned URL), SQS, DynamoDB (items and Prettify jobs)
- **AI:** a cheap vision model on Bedrock for the photo check; Gemini Nano Banana 3 for Prettify

Prettify is about 90% of running cost, so it has a hard cap per user. The Gemini API key stays in SSM Parameter Store, never in the app.

## Agent skills

### Issue tracker

Issues and specs live in GitHub Issues (`jinheng-pang/thrix`, public). See `docs/agents/issue-tracker.md`.

### Triage labels

The five default labels, unchanged. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
