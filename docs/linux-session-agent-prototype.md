# Linux session-agent prototype test

This branch extends the Ubuntu 24.04 X11 Talos multiuser-static setup to test
[Taskcluster PR 9711](https://github.com/taskcluster/taskcluster/pull/9711).
It keeps the root controller and root-only credentials, and starts the task
user's agent through GNOME autostart. The root service sets
`GW_SESSION_AGENT=1` and uses `/usr/local/bin/generic-worker-session-test`;
Puppet continues to install the released Generic Worker separately.
The prototype is built from a newer Taskcluster revision than the packaged
v115.0.1 proxy and livelog; their interoperability must be checked in the
test, rather than inferred from a successful binary build.

The prototype binary must be built from the exact Taskcluster revision chosen
for the test, transferred to the approved host, verified by checksum, and
installed at that path as root-owned mode `0755`. The worker refuses to start
if the file is missing, a symlink, not root-owned, or writable by group or
other users. Installing the binary and applying this branch to a host require
explicit host-specific fleet approval. This branch enables the experiment for
the Ubuntu 24.04 X11 Talos profile, so only a deliberately selected canary
should follow it.

Install the binary before applying the branch. GNOME reads the autostart entry
when the task user logs in, so applying the catalog to an already logged-in
session does not itself start the agent; plan a reboot or new login. The root
worker waits for the agent and must not claim work before it is ready.

On the Ubuntu 24.04 X11 canary, a Raptor task acquired a performance-profile
hold with the experimental power-profile polkit rule removed. Its processes
were in the GNOME user-manager cgroup, but logind did not identify the agent
PID as belonging directly to a session. Polkit 124 can fall back from a
process to its systemd user-manager owner and that user's graphical session.
The active desktop and this fallback appear to explain authorization; the
check does not prove how other actions or workloads will be authorized.

This behavior depends on the OS, polkit, and session configuration. Future
versions could change or remove the fallback, and an inactive or unavailable
graphical session could deny authorization. Validate the actual task behavior
on each supported image and after relevant OS or polkit updates; do not assume
that a running agent alone establishes authorization.

Check that the session agent starts as `cltbld`, the controller runs as root,
and their versions and Puppet revision match the intended test before running
a task. Verify the task result and post-task reboot and worker recovery. A
session-agent SIGKILL test produced a failed task and automatic reboot recovery
on a worker configured for one task per boot; surviving task processes before
reboot and recovery without that reboot remain unverified. Resource accounting
also remains unvalidated. Do not count a task as revision-specific evidence
unless the applied revision and component versions match at task start.

In cancellation tests, both this prototype and a stock v115 worker continued
until the next claim renewal, approximately 17 minutes after cancellation.
Treat improving that delay as separate upstream work. The prototype agent is
designed to kill the task process group and the test confirmed the parent was
killed, but independent observation of child cleanup before reboot failed.
Follow up on child cleanup without blocking this prototype on another test.
The canary reboots after each task, limiting the lifetime of survivors only if
the reboot succeeds; this is not evidence for workers that run multiple tasks
per boot.
