# Mac mini Papertrail rollout

1. Use Puppet to select physical Mac minis, independent of worker pool. Include Intel R8 and Apple silicon, production and staging, and minis used as VM hosts. Leave VM guests and existing signing log routes unchanged.
2. Use the Papertrail destination supplied by Vault. Do not put a production hostname or port in the repository. Verify that each participating pool receives `papertrail.host` and `papertrail.port` in its local Hiera secrets (`/var/root/vault.yaml`) before rollout.
3. Validate the Puppet catalog with Intel R8, M4, and VM facts. Check the rendered destination, collector dependencies, service state, and behavior on a second apply.
4. Canary on one staging R8 and one Apple silicon mini. After Puppet converges, send a unique message with `logger`, then confirm it appears under the expected hostname in Papertrail. Check that worker tasks still run and the collector does not restart repeatedly before expanding to production.
