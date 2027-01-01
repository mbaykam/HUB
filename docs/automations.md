# HUB automations

[Documentation](README.md) · [Knowledge](knowledge.md)

The PWA's **right panel → Tasks → Routines** manages scheduled and conditional work alongside Goals, independently of an open conversation. Use **New task → Run on a schedule or condition** to add one. It adds no automation dashboard to Home. A permitted character can also manage tasks with hub_automation_manage in response to the user's natural-language request.

Choose a configured character and purpose, then a trigger:

- A single absolute time.
- A fixed interval of at least five minutes.
- Selected weekdays and local time in an IANA timezone, including DST handling.
- A public HTTPS source changing, containing text, or crossing a numeric JSON field threshold. The first check establishes a baseline unless requested otherwise. Simple checks do not call a model; an observed change triggers it.
- An optional field condition on host.started, task.completed, task.failed or knowledge.archived. Task events refer to specialist work, not every chat greeting.

Each job exposes its purpose, character/model, next time, status, tools, missed execution policy, daily run and estimated-cost limits, model step/output limits, notification preference and run history. Edit, pause, resume, cancel and manual test actions use concurrency checks; stale saves preserve another device's changes. Completed task sessions can be opened from history.

Back, Close, Escape and the panel's back gesture keep unsaved form changes open.
Save the settings or choose **Değişikliklerden vazgeç** (Discard changes) before
leaving. Discard restores the saved settings, or an empty new form, without
saving or running a task. A failed save leaves your edits available to retry.
This protects navigation inside the panel; it does not retain drafts after a
page reload or closing the browser.

For longer outcomes, load the active [Goals](goals.md) in the editor and select
a linked goal. The trigger queues that goal from its checkpoint, with its own
character and allowance, without an additional automation model request. It
does not start a draft or override a human pause; its successful trigger receipt
does not mean the goal has finished.

A task has 20 rounds of tool calls (up to 30) and 10 minutes. After the last round its tools are refused and it is asked to answer with what it found. This is a guard against a run that never ends, not a budget.

Tasks and the heartbeat made in a chat or on the iPhone use the light model: the voice character's model, or another small one, when a subscription covers it. HUB never picks a model that is paid per use for this; without a light model the task uses the main one. Set `model` to `main` for work that needs judgement. Runs on a subscription are limited by the number of runs a day, not by the estimated cost.

A task can also run on a mode or on one chosen model (`runner`). With a mode it uses that mode's model and instructions, and its fallback model when the first one is unavailable. A mode or model that is gone falls back to the automatic choice. A watch can stop on a day or after it has told the user something (`stop`); it then counts as finished and can be started again. Reminders use no model and have neither setting. The iPhone's Schedule page shows all of this, with the emails HUB waits for.

A test the user asks for starts even while their chat is busy. After three failures in a row the iPhone is told, and again when six pause the task; a message that could not go out is tried after the next failure.

Default tools are read-only search/knowledge tools intersected with character permissions. Additional tools require explicit permission in the saved task. Results are retained in the PWA.

Every execution gets a durable receipt before dispatch. Only an observed successful native turn with a final result counts as completed. Quota failures retain the job and block the provider across background queues. Use explicit provider recovery after restoring capacity. A quota failure after possible external actions pauses the task for review instead of replaying it. Power loss during execution leaves an interrupted receipt and requires review.

Local jobs run only while the computer and HUB are online. Choose either one catch-up execution or skipping missed executions; repeats do not replay every missed interval. Daily budget pauses retain the job. Cost guards are estimates, not guarantees of an exact provider bill. Public watches reject private-network addresses, authenticated URLs and oversized responses.

Native Harness schedule_create/list/delete remains available for reminders inside a live conversation. Its dispatch receipt is different from the HUB-wide service and is not presented as successful model execution.
