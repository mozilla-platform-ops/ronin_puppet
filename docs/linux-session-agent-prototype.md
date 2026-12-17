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

Check that the session agent starts as `cltbld`, the controller runs as root,
and their versions and Puppet revision match the intended test before running
a task. Compare the task's logind session and `powerprofilesctl` behavior with
the existing GNOME-started worker. Verify the task result and post-task reboot
and worker recovery. Agent death, resource accounting, and a real graphical
workload remain unvalidated. Do not count a task as revision-specific evidence
unless the applied revision and component versions match at task start.
