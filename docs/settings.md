# HUB settings and background work

[Documentation](README.md) · [Voice](voice.md) · [Goals](goals.md) · [Knowledge](knowledge.md)

Open **Settings → HUB → Assistants** in the PWA. This is where you manage
Characters, Speech, Models & providers, Knowledge AI, usage and voice
history. **AI instructions** has the shared and character instruction files.
General settings retain language, conversation display and permission defaults.
The PWA hides inherited deployment-only Models, Plugins and Agent presets pages;
their underlying host configuration and stored settings remain available.

## Your day

The home planner separates **Agenda** and **To-dos** into tabs. Add a task in one
line, or choose **Soon** / **Later** to switch lists. Open the date in Agenda to
show the month; **Close calendar** returns to the day's entries. Extra item fields
live under **More options**. **Open** shows the full planner. During voice calls,
the assistant's steps remain separate from your personal commitments.

## One speech system, individual voices

**Speech** sets the recognition model, recognition language, synthesis engine,
spoken language and synthesis quality for every new call.
The initial shared configuration comes from your existing voice character;
installing this version does not change that character or its selected model.
An ongoing call keeps its admitted configuration.

In **Characters → a character → Voice**, choose and audition a voice. You cannot
change its speech engines there. If an older voice belongs to a different engine,
the shared default is used until you choose a compatible voice. Original legacy
settings are retained. Engine availability is checked before speech starts.

## Fallback model of a mode

In the iPhone app, **Settings → Modes → a mode → Fallback model** chooses the model
that takes over when the mode's own one cannot be reached, has used up its limit or
is refused by its provider. HUB tries the first model twice more after a connection
error, then switches in the same reply; tools that already ran are not run again. The
chat names the model that wrote the reply and why. While a limit lasts, new messages
go straight to the fallback; the first model comes back by itself. If neither works,
the message fails as it does without a fallback. Choose a model of another provider:
one used-up plan would stop both.

## Models and their options

In **Characters → a character → Capabilities**, memory reading, saving notes and
Skills have separate collapsed permission groups. Expand a group to choose
individual tools. Existing partial selections are preserved; enabling a whole
group explicitly allows its tools. Legacy memory tools are unavailable when the
second-brain profile is active. Existing legacy data is retained.

**Full prompt** shows the latest actual conversational request captured for that
character since HUB started. It includes the entire system text, messages, tool
schemas and model options, and can be downloaded as JSON. Refresh after sending
a message to that character. Inspection makes no model call and does not save
unsaved character edits. Requests stay in host memory only, with a 32 MB limit
per request; an oversized request is marked unavailable rather than truncated.
This is the HUB dispatch request before adapter translation. Provider-added
hidden instructions, transport framing and exact server token IDs are not exposed.
Auxiliary title-generation and compaction calls do not replace this display.

[Full prompt on a phone, using an isolated example](assets/full-prompt-preview.png).

The browser shows provider-advertised input types, context, output capacity,
prices, parameter names and disclosed defaults. Catalogue refreshes retain the
full supported-parameter list and do not change your selected model. Existing
cached data remains available when a refresh fails.

Choose a model inside a character to set its reasoning effort, output-token
limit and supported temperature. Empty values retain defaults. Reasoning levels
come from the exact installed adapter/model route, including new level names;
HUB does not add a fixed universal list. Unsupported saved levels are marked
unavailable rather than silently replaced. Character overrides also reach voice
conversations and delegated character work; task-specific limits can cap outputs.

Some provider capabilities, such as tool choice, structured responses and other
sampling controls, have no per-character override in the current adapter. They
are listed explicitly with that limitation. A provider that publishes only model
names cannot reveal a complete parameter schema. The controls do not claim to
infer undocumented capabilities or bypass adapter limitations.

OpenRouter publishes [`supported_parameters` and model properties](https://openrouter.ai/docs/api/api-reference/models/list-all-models-and-their-properties).
Its [parameter guide](https://openrouter.ai/docs/api_reference/parameters) explains
provider-side controls. Codex reasoning availability [depends on the model and client](https://learn.chatgpt.com/docs/config-file/config-reference).

**Models & providers** in Settings browses the catalogue, favorites and available
connections. Adding an available model does not change a character or connect a
new account. Choose the model for a character afterward. New provider credentials
remain a host setup step; character settings never contain API keys.

## One Tasks screen

The right panel has **Knowledge** and **Tasks**. Tasks combines your existing
goals and automations in one list, with All, Goals, Routines, Needs attention and
Finished filters. Open, Pause and Resume operate on the original stored jobs;
existing schedules, permissions, checkpoints and history are preserved.

Choose **New task → Work toward a goal** for an outcome with completion criteria
and an owner character. Save a draft, then Start. The advanced tabs provide the
plan, approach, resources, limits, schedule and recorded results.

Choose **New task → Run on a schedule or condition** for one-time, interval,
calendar, public-source monitoring or HUB-event work. Select its character and
trigger. Detailed limits, tools and notifications remain under advanced controls.
Goals can also have recurring starts; a routine can wake a linked goal. A paused
goal remains paused. Work requires the HUB computer to be running; closing the
PWA does not stop it. Quota, budget and approval requirements still apply.

## Knowledge colors and workspace scope

Confirmed domains share a domain color. Locally suggested communities use their
own display group; these do not create memberships or factual links. Unassigned
records have individual tints until organized. **Colors & memory scope** explains
the legend in both graph views.

Knowledge is one shared vault across workspaces and characters. A workspace is
the working folder for files and tools; changing it does not create a new memory
vault. Character tool permissions still restrict access. Domain organization is
independent of workspace folders. Review or admit data deliberately when it
should become available to assistants using that shared memory.
