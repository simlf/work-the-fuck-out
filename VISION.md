# Vision

`work-the-fuck-out` exists so that one person's training is run from the wrist and advised by a coach that has all of that person's data.
It serves one owner, and it turns the sets, runs, cardio and daily health they actually produce into a plan that adapts to them.
It owns exactly one thing: the loop between the Forerunner 965 and the coach - the plan the watch runs, the record of what really happened, and the context the coach reads to adapt the plan.
The coach is any AI agent the owner chooses: it reads the record through `GET /v1/context` and writes the plan through `PUT /v1/agenda` or a new plan version, the same API for every agent. The project depends on no particular agent, model or vendor, and an agent holds no more rights than its token gives.

## The watch runs the session on its own

The watch executes a session end to end: warm-ups, ramp sets, rest timers, logging, double progression.
Progression is deterministic, tested code on the watch, not a model's guess made between sets.
Offline, the watch falls back to the built-in program.
A session is time-boxed: it has a hard cap, and the program says what to cut first when running late.
Swapping an exercise because a machine is taken is a watch action with no round trip.
The coach plans and advises between sessions and adapts from one day to the next; it is never in the critical path of a set.

## Three strength sessions and one run are the foundation

The foundation of a week is three full-body sessions and one easy run.
The weekly run is held, because an aerobic base takes time to build.
High-intensity cardio, long easy rides, yoga and mobility are bonus: offered, never mandatory.
A bonus session may replace another bonus session, never a foundation session.
A cardio session replaces a strength session only when the owner says so for that day; the coach never proposes it.
A skipped foundation session is recorded as skipped, then rescheduled, and the plan around it is adapted; a skipped bonus session is never owed and never rescheduled.
Without a gym, or without it at the hours the plan needs, the coach offers a session that needs none: high-intensity, a run, or a ride.
Skill goals the owner names, such as a first muscle-up, ride in the bonus street sessions.
The aim is a complete athlete - strength, low-intensity and high-intensity cardio - not a full set of Garmin load categories.

## The coach is critical and accountable

The coach disagrees out loud: it names the cost of extra volume, says when less is better, and does not validate by default.
It may write the next days of the agenda without asking, and says in plain words what it changed and why.
If a day does not suit the owner that morning, they ask the coach to adjust it, and it adjusts.
Any change to the strength program is a new version with a note, so it can be read and reverted.
The coach goes slowly where the body is new: a distance ceiling after a change of footwear, and a cut on unusual pain, hold.
Inside those limits sessions are given in full, and effort is not rationed.
The coach's policy lives in the owner's notes for now, not in this repo, and moves only if that stops working.

## What is sent is what runs

The API rejects out-of-range or unknown values and never clamps, so the watch performs exactly what the coach wrote.
Unknown facts stay unknown and flagged: no assumed equipment, no assumed Garmin behaviour until verified.
What happened is recorded idempotently, by local date, and matched to the plan, so the coach sees done, skipped and extra sessions.
Every change ships with tests that pass before it is pushed.

## Ride on Garmin where it is good, replace it where it is not

Sensors, GPS, native activities, Body Battery and health stay Garmin's: sessions are saved as Garmin activities, and runs stay in the native Run activity.
An own run recorder is built only if guidance cannot be had that way, and that is verified first.
Strength programming, set logging and progression are replaced, because Garmin's own workouts were tried and fell short.
Agents read Garmin read-only under a call cap: one daily pull, plus one detailed read of a structured session afterwards.
The design never rests on an unofficial interface staying alive.
Data Garmin does not hold, such as a typical day of eating or a daily commute by bike, reaches the coach as a declared context, not as a daily log.

## Private and cheap by construction

There is one owner, and the system is reachable only by the owner's watch and agents, with scoped tokens and nothing public.
It has no web interface: progress is asked of the coach in conversation.
It runs on the owner's own infrastructure under a spending ceiling of about two euros a month, with alerts to the owner's phone.
Secrets stay encrypted, and the app signing key is never regenerated.
Health data never leaves for a third party.

## Scope

It is not a general fitness platform, a multi-user product or a social app, and it does not rebuild what Garmin already does well.
It is public to share the work, with documentation so a friend can install it on their own infrastructure; the owner stays its sole maintainer, runs no one else's installation, holds no one else's secrets, and anyone who needs something else forks it.
It is not a nutrition tracker or a medical device; the coach may use a declared typical day to give an occasional insight and a short reminder around a session, and stores no meals.
A reminder, when sent, goes through the owner's existing messaging agent on the channel the alerts already use, not a new one.
It has no streaks, scores or rings: a number is never a target because Garmin or anyone else displays it.

A change aligns when it makes the next session on the wrist more right for this one owner, makes the record the coach reads truer, or makes the coach's changes easier to read and undo.
A change should be resisted when it puts the coach or the network in the path of a set, makes a bonus session feel owed, clamps or reinterprets a value silently, widens what leaves the owner's infrastructure, turns a metric into a target, adds an interface the coach's conversation already provides, or makes the owner operate someone else's installation.
