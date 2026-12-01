NAMESPACE ?= kubequest-app
TARGET_URL ?= http://kubequest-app
THREADS ?= 8
# Adjust threads number to increase or decrease the number of concurrent requests per seconds of the stress test

stress-test: ## Run a stress test on the application
	@echo "Cleaning up previous tests (if any)..."
	-kubectl delete pod load-generator -n $(NAMESPACE) --ignore-not-found=true
	@echo "Launching stress test on $(TARGET_URL) ($(THREADS) threads) in namespace $(NAMESPACE)..."
	kubectl run load-generator --image=busybox --rm -it -n $(NAMESPACE) -- /bin/sh -c "i=1; while [ \$$i -le $(THREADS) ]; do while true; do wget -q -O- $(TARGET_URL) > /dev/null; done & i=\$$((i+1)); done; while true; do echo -n '💣'; sleep 0.1; done"