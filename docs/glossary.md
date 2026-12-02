# Glossary

**Claude Keeper**: the app. Its executable is both the **setup window** (opened from Finder) and
the **agent** (started by launchd with `run`).
*Avoid:* wizard, daemon.

**Instance**: one copy of Claude desktop with its own user-data dir: `/Applications/Claude.app`,
or Claude started from a launcher.
*Avoid:* app, window.

**Launcher**: the small app that opens an instance other than the default instance, by running
Claude's binary with another data directory. Claude Keeper makes launchers with "Add Instance…";
Parall makes them too. See [instances.md](instances.md).
*Avoid:* shortcut, clone, copy.

**Duplicate**: one of two or more Claude processes that run on the same data directory. See
[instances.md](instances.md).
*Avoid:* extra instance, third instance.

**Default instance**: `/Applications/Claude.app`, the one ShipIt relaunches. Prose aimed
at Parall users may call it "unprefixed"; code may not.
*Avoid:* unprefixed.

**Update attempt**: the `update-attempt` file that an instance writes into its user-data dir when
it quits itself to install an update, and that its next launch consumes.

**Update check**: one run of Claude Keeper's `check-for-updates` role, which asks Sparkle whether a
newer Claude Keeper exists and installs it. The agent launches one a day. Not to be confused with an
update attempt, which is about Claude.

**Donation reminder**: the panel that the `donation-reminder` role shows once, 14 days after setup
was first completed, to ask for a donation.
*Avoid:* nag, popup.

**Owed instance**: an instance that is down because it quit for an update, or because the keeper
quit it, and that the keeper must relaunch.

**Blocking**: an update attempt is blocking while the installed version still equals its
`fromVersion`, which means that running instances keep ShipIt from installing.

**Session**: one Claude Code CLI process under an instance, plus the tools that it runs.

**Quiet**: an instance whose sessions have all been idle for 5 minutes.

**Placement**: the desktop (Space ID and its 1-based number) where an instance's largest window
was last seen.

**Link**: a `claude://` URL. Claude has no universal links.
*Avoid:* deep link, universal link.

**Router**: the role in which Claude Keeper receives a link from LaunchServices and forwards it to
an instance.
*Avoid:* interceptor, proxy.

**Sign-in link**: a link that completes a flow that the user started in one instance (magic link,
SSO callback, connector sign-in callback, `claude://login/`).

**Last-active instance**: the instance that was most recently frontmost, as the agent recorded it.

**Chooser**: the panel in which the user picks the instance that opens a link.
