-include .env.aws

reset-cluster:
	@test -n "$(AWS_ACCESS_KEY_ID)" || (echo "Missing .env.aws (copy .env.aws.example to .env.aws first)" && exit 1)
	@echo "⚠️  Remise à zéro complète du cluster (irréversible)"
	@read -p "Tape RESET pour confirmer : " confirm; [ "$$confirm" = "RESET" ] || (echo "Annulé." && exit 1)
	@echo "→ Restauration des volumes depuis etat_0 (replace-root-volume)..."
	aws ec2 create-replace-root-volume-task --instance-id $(VM1_INSTANCE_ID) --snapshot-id $(SNAP_VM1_ETAT0) --delete-replaced-root-volume > /dev/null
	aws ec2 create-replace-root-volume-task --instance-id $(VM2_INSTANCE_ID) --snapshot-id $(SNAP_VM2_ETAT0) --delete-replaced-root-volume > /dev/null
	aws ec2 create-replace-root-volume-task --instance-id $(VM3_INSTANCE_ID) --snapshot-id $(SNAP_VM3_ETAT0) --delete-replaced-root-volume > /dev/null
	aws ec2 create-replace-root-volume-task --instance-id $(VM4_INSTANCE_ID) --snapshot-id $(SNAP_VM4_ETAT0) --delete-replaced-root-volume > /dev/null
	@echo "→ Attente que toutes les VMs soient running (~3-5 min)..."
	sleep 90
