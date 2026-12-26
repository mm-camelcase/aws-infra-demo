.PHONY: check

# The one check command. It runs offline format checks only:
# terraform fmt for the .tf files and terragrunt hclfmt for the .hcl files.
# The second line is the "Check HCL Formatting" step of the workflows' checks
# job, run over the whole repository.
# It does not run terragrunt validate, plan or apply. Those need the AWS
# account and the remote state, so they run only in the workflows.
check:
	terraform fmt -check -recursive -diff
	terragrunt hclfmt --terragrunt-check --terragrunt-diff
