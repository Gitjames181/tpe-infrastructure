.PHONY: deploy

deploy:
	cd ansible && SOPS_AGE_KEY_FILE=~/.age/tpe.key ansible-playbook playbooks/deploy.yml
