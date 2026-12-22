.PHONY: deploy check ci
deploy:
	bash deploy.sh
check:
	bash run-checks.sh
ci:
	gitlab-ci-local build test deploy tag
