---
name: respond-to-kritika
description: Respond to kritika's review findings on a pull request in this repo. Reads the open findings through the kritika MCP server, checks each against the code at the PR head, then fixes, rebuts, asks about or dismisses it, and posts thread replies that say an agent wrote them. Use when asked to "address kritika's review", "respond to the review", "handle the findings", "reply to princess-mabel", "dismiss that finding", or after kritika posts findings on a PR.
argument-hint: "[PR number or URL; defaults to the current branch's PR]"
---

# Respond to kritika

kritika is the AI pull request reviewer in `kubernetes/apps/kritika/`. On
GitHub it posts as `princess-mabel[bot]` and is mentioned as
`@princess-mabel`. Read the login off a finding's comment rather than
trusting this line: `gh api repos/dsluo/homelab/pulls/comments/<forgeCommentId> --jq .user.login`.

How kritika treats replies is documented at
<https://kritika.home-operations.com/reviews/> ("Commands" and "Replies in
finding threads"), and its MCP tools at <https://kritika.home-operations.com/mcp/>.
Read the markdown source rather than the rendered site:
`gh api repos/home-operations/kritika/contents/docs/src/content/docs/reviews.md --jq .content | base64 -d`
(`mcp.md` for the tools). The rules below come from those pages; when they
disagree, the docs win.

## How kritika weighs a reply

A reply from someone with write access, in an unresolved thread:

- **Ends the finding** when it shows the finding wrong, or decides to keep
  the code as it is and gives a reason (a known limit, an intended
  behavior). kritika then dismisses the finding and resolves the thread.
- **Ends nothing** when it claims the finding is fixed, acknowledges it,
  promises a later fix, or asks a question. A fix counts only once a later
  review sees it in the code.
- kritika answers a question, a disagreement, a decision or a claim worth
  checking against the head. It stays silent on acknowledgements and
  settled points. After it has replied three times in a thread, it answers
  only replies that mention the bot.
- `@<bot> dismiss <reason>` in the thread dismisses the finding for good,
  with no debate. Resolving the thread on GitHub also dismisses it, unless
  GitHub marked the thread outdated, in which case it counts as a fix.

Severity says where the harm lands: `p0` must be fixed before merging, `p1`
is recommended, `p2` is optional.

## Procedure

### 1. Find the PR and its review state

Take the PR from the argument, or the current branch:
`gh pr view [<n>] --json number,url,headRefName,headRefOid,state`.

Call the kritika MCP `get_pull` with `repository: dsluo/homelab` and the
number. Compare its `headSha` with the newest review's:

- A `job` for the head that is waiting or running: tell the user a review
  is in progress, and ask whether to wait or work from the older review.
- The newest completed review is for an older commit: its findings may
  already be fixed or moved. Say so, and check each against the head.

If the kritika MCP server is not connected, stop and tell the user: it needs
`KRITIKA_TOKEN` in `.env`, from the dashboard's **Settings → API tokens**.
Do not fall back to kritika's comments. They keep fixed and dismissed
findings beside open ones, and leave out findings that are only in the
summary, so they cannot give the open set this procedure works from.

### 2. Collect the open findings

Call `get_review` with the newest completed review's `id`. Work through the
findings whose `status` is `open`. For each, note `severity`, `path`,
`line`, `title`, `explanation`, `suggestedFix`, `agentPrompt`,
`forgeCommentId` and `postedInline`.

A finding with `postedInline: false` has no thread, so there is nothing to
reply in or dismiss. Fix it, or tell the user it stays open.

### 3. Read each thread

Earlier replies change what to say. For each inline finding:

```sh
gh api repos/dsluo/homelab/pulls/<n>/comments --paginate \
  --jq '.[] | select(.id == <forgeCommentId> or .in_reply_to_id == <forgeCommentId>) | {id, user: .user.login, created_at, body}'
```

Count the bot's replies. At three, a new reply must mention the bot to get
an answer.

### 4. Check each finding against the code

Read the file at `path` around `line` on the PR head. `agentPrompt` and
`suggestedFix` were written against the reviewed commit, and kritika can be
wrong: confirm the claim before acting on it. Then pick one action:

| Action    | When                                                             | What gets posted                                                   |
| --------- | ---------------------------------------------------------------- | ------------------------------------------------------------------ |
| Fix       | The finding is right and worth fixing in this PR                 | Nothing. Push the fix; the next review marks it addressed          |
| Rebut     | The finding is wrong                                             | A reply with the evidence: file and line, doc, command output      |
| Keep      | It is right, but the code stays as it is for a stated reason     | A reply giving the decision and the reason                         |
| Ask       | Something about the finding needs kritika to explain             | A reply with the question; it answers in the thread                |
| Dismiss   | Out of scope or deferred, and no debate is wanted                | `@<bot> dismiss <reason>`; name the issue or PR it is deferred to  |

Do not reply "fixed" to a fixed finding: it ends nothing and makes kritika
spend a model call comparing the claim with the head. Do not promise a
later fix either: dismiss it with the reason instead.

### 5. Show the plan and get a go-ahead

Replies and dismissals are public, and a dismissal lasts. Before posting
anything, show the user a table of each finding (severity, `path:line`,
title), the chosen action, and the full text of every reply. Post only what
the user approves. Approval covers the replies shown, not later ones.

### 6. Act

**Fixes:** edit, run `just test` when `kubernetes/` changed, commit on the
PR branch following CLAUDE.md (`type(scope): subject`, `Assisted-by`
trailer), and push. Never push to `main`.

**Replies and dismissals:** write the body to a file in a temp or scratch
directory, then reply in the finding's thread:

```sh
gh api repos/dsluo/homelab/pulls/<n>/comments/<forgeCommentId>/replies \
  -f body="$(cat <file>)"
```

The GitHub MCP server's `add_reply_to_pull_request_comment` does the same.

Keep a reply short and aimed at kritika's rule: one point, with its
evidence. Put a dismissal's reason on the command's own line.

**Every reply ends with the agent tagline.** After a blank line, the last
line names the model (with its thinking level, when one is set) and the
harness, as the `Assisted-by` trailer does in commits:

```
The 30s timeout is upstream's default for this chart (values.yaml line 41);
lowering it drops slow kopia snapshots, which is why it is unset here.

Posted by an agent: Claude Opus 5 xhigh (Claude Code)
```

```
@princess-mabel dismiss Deferred to #2310, which moves the dashboard to the gateway Webapp.

Posted by an agent: GPT-5.6 Sol high (Codex CLI)
```

### 7. Follow up

After pushing fixes, call `get_pull` until a review of the new head
completes, then `get_review` on it:

- Fixed findings should show `addressed`.
- Rebutted or kept findings show `dismissed` once kritika concedes, with
  `dismissSource: conceded`. If kritika stood by a finding, read its reply
  in the thread and go back to step 4 for that finding.
- Report any new findings the fixes introduced.

`list_followups` shows whether kritika answered each reply, and the
`reason` when it ignored one (for example, `does not mention @princess-mabel`).

End with a short report: what was fixed (with commit), what was replied to
or dismissed (with comment links), and what is still open.
