# 0012: What fills a context, and whose use it is

Status: accepted (2026-12-14)

## Context

ADR 0008 gives two numbers per session: how full its context window is, and how much of the account's
limits is gone. Neither says why. A person who sees 60% cannot tell whether that is their conversation,
four MCP servers they never call, or a memory file; and a person who sees the five-hour limit climb
cannot tell which of five sessions is climbing it. Claude Code answers the first with `/context`, which
has no machine-readable form, and the second not at all.

The constraints of ADR 0008 stand: no credentials, no request to Anthropic, no change to the user's
Claude Code settings.

What a session's own record on disk holds (not a documented format; read on 2.1.339 to 2.1.346):

- `api-request-shape`: the system prompt and every tool definition of a request, as sent.
- Attachments for each listing Claude Code announces to the model: tools known by name only
  (`deferred_tools_delta`), what each MCP server says about itself (`mcp_instructions_delta`), skills
  (`skill_listing`), agent types (`agent_listing_delta`), memory files (`instructions`), skills loaded
  in full (`invoked_skills`), and the small notes of a session (environment, date, hook reports).
- The conversation: prompts, replies, tool calls and their results, with `compact_boundary` where the
  earlier part was replaced by a summary.
- `message.usage` of every response, in the session's file and in one file per subagent
  (`<session>/subagents/agent-<id>.jsonl`).

## Decision

**The breakdown is measured from the record and fitted to the exact total.** `ContextBreakdown` goes
through the transcript once and keeps sizes and names, never text: bytes of the system prompt, of the
tools of each server, of each listing, of each memory file, and of the conversation since the last
compaction by kind and by tool. Bytes become tokens at 3.3 bytes a token (3.1 to 3.4 on real sessions),
then every part is scaled so that the parts add up to the one exact figure there is: what the last
request read, from the status line or from the last response. When the scale needed is outside what
token densities really are (0.6 to 1.7), the parts keep their own estimate and the difference is shown
as "not measured" instead of being spread over parts it does not belong to. The panel marks every part
with "≈" and says where the total and the parts come from.

**Parts are attributed to who brought them.** An MCP server owns its tool definitions, its
instructions, and what its tools were asked and returned in this conversation. A plugin owns the
skills and agent types named `plugin:…` and is named under the servers it brings. A server's real name
comes from its instructions (`claude.ai Figma`, `plugin:supabase:supabase`); a server that sent none
is known only by the reduced spelling in its tool names.

**Use is shared out by weight, never shown as money.** The limits are not counted in plain tokens and
Anthropic does not publish their formula. The list prices of the API are the one public statement of
what a token is worth: output five times input, a cache write 1.25 times, a cache read a tenth, each
times the model's price. `UsageWeight` uses them only as proportions. A session's share is its weight
over the weight of everything this Mac sent in the open five-hour window, subagents counted with the
session that started them. Where the account's limit is known, the share is also given in points of
that limit, with the condition that it holds if the account was used on this Mac. The price table is
in the code and will age; an unknown model gets the middle of the range.

**Money is shown only when Claude Code says it.** `cost.total_cost_usd` of the status line is quoted
as Claude Code's own figure at API rates, with the note that a subscription does not pay it.

**The panel names what would help**: a server that takes room in every step and was not called in this
conversation (with the way to the project's MCP servers, where it can be turned off for new sessions),
tool results that hold most of a filling context, memory files above 5,000 tokens.

## Consequences

- The reading costs a pass over the transcript: 0.02 s for a 2.7 MB file, 0.8 s for 216 MB, off the
  main thread and only when the panel is opened.
- Everything here rests on an internal format. A missing entry type leaves its part out; the fit then
  moves the difference to the other parts or, past the limits above, shows it as not measured. The
  types read are listed in `ContextScan`; ADR 0009's check of a new Claude Code version should include
  opening this panel.
- A share says nothing about use on other devices or in claude.ai; the panel says so.
- Subagent requests are not in a session's context reading (Claude Code does not count them there) but
  are in its use; the panel states both.
