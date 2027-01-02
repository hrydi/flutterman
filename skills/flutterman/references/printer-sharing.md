# Sharing a printer through the web app

For a printer that is connected to one computer only, for example by USB. Its owner
keeps a **station** page of the web app open; colleagues send jobs to it from their own
computers. Only the owner's computer needs Flutterman. There is no central server: each
web app stores its own queue.

```
colleague ──job──> web app backend <──claim/report── station page ──> Flutterman ──> printer
```

- Browser SDK: `https://github.com/hrydi/flutterman/releases/latest/download/flutterman-share.js`
- HTTP contract, job states and rules:
  `https://github.com/hrydi/flutterman/blob/main/docs/SHARE.md`. Read it before
  implementing; the backend has to provide every endpoint in it.
- Working backends for Node.js and PHP, with a shared SQL schema:
  `https://github.com/hrydi/flutterman/tree/main/example/backends`. Start from these.

Rules that are easy to get wrong, and why they matter:

1. **The server builds the document.** The sender only names it. Otherwise a colleague
   could print anything in the owner's name.
2. **A job is claimed once**, with a conditional update that must change exactly one row.
   Two tabs asking at the same time would otherwise both print.
3. **Never reprint automatically.** A job that was claimed but not reported is
   `uncertain`; only a person looking at the paper knows whether it printed.
4. **`requestId` is unique per user**, so double clicks and retries print once.
5. **Answer 404, not 403**, for stations and jobs of another office, so their existence
   does not leak.

Check the result with the conformance tool in the Flutterman repository, against a test
server, as it creates real stations and jobs:

```
dart run tool/share_conformance.dart config.json   # see tool/share/config.example.json
```
