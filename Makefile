.PHONY: deploy drift-check drift-apply

deploy:
	cd ansible && SOPS_AGE_KEY_FILE=~/.age/tpe.key ansible-playbook playbooks/deploy.yml

# Scoped --check --diff for a host/role; writes docs/drift/actual-*.md.
# Example: make drift-check ARGS="--host tpe-dbx1 --tags mysql"
drift-check:
	@scripts/drift-check.sh $(ARGS)

# Apply after human review of the matching drift-check report.
# Requires a matching docs/drift/actual-${host}-*.md from the last 30 minutes.
# Example: make drift-apply ARGS="--host tpe-dbx1 --tags mysql"
drift-apply:
	@scripts/drift-apply.sh $(ARGS)
