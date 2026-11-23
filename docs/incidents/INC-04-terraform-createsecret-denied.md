# INC-04 — Terraform apply stops at CreateSecret

| | |
| --- | --- |
| Date | 2026-11-23, 16:24 (UTC+7) |
| Bank case | IAM-001 (repeat: deployer lacks permission for a new resource type) |
| Environment | AWS, us-east-2, Terraform run from the operator's Mac |
| Status | `RECOVERED_PASS` |

**Baseline.** 40 resources running. Change under review: a Secrets Manager secret for the API's database login, an inline policy letting the EC2 role read it, and outputs. Reviewed plan: `4 to add, 0 to change, 0 to destroy`.

**Symptom.** `terraform apply tfplan` created `random_password.app_db`, then stopped:

```
Error: creating Secrets Manager Secret (orderflow/app/database): ... AccessDeniedException:
User: arn:aws:iam::<ACCOUNT_ID>:user/orderflow-operator is not authorized to perform:
secretsmanager:CreateSecret on resource: orderflow/app/database
because no identity-based policy allows the secretsmanager:CreateSecret action
```

No customer impact: nothing on AWS had changed.

**Reading the error.** Who: `orderflow-operator`. What: `secretsmanager:CreateSecret`. Why: *no identity-based policy allows*, which means nothing grants it (not an explicit deny).

**Root cause.** The deploy permissions were written for the services used on 2026-11-12. Secrets Manager, and inline policies on the EC2 role, were new to this change.

**Fix.** A separate customer managed policy, [`orderflow-operator-terraform-secrets`](../iam-policies/orderflow-operator-terraform-secrets.json), attached to the operator: the secret lifecycle actions Terraform calls (create, read back, tag, update, delete) limited to secrets named `orderflow/*`, and `iam:PutRolePolicy`-family actions limited to `orderflow-ec2-role`.

**Re-test on the original path.** Not re-applying the old plan (it was stale once state changed). New plan: `3 to add, 0 to change, 0 to destroy` (the password was already in state). Apply: `Apply complete! Resources: 3 added, 0 changed, 0 destroyed.`

**Prevention.** Before adding a new resource type, list the API calls Terraform makes for it and grant them first, scoped by name. Later: generate the deploy policy from CloudTrail activity (IAM Access Analyzer) instead of writing it by hand.

**Interview story.** A Terraform apply failed halfway with AccessDenied on CreateSecret. I read the error as who, what and why, saw it was a missing allow rather than a deny, added a narrowly scoped policy for that service, re-planned instead of reusing the stale plan, and Terraform finished only the three remaining resources.
