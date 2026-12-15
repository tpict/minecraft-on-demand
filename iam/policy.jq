# Pike 1.0.17 puts managed policy lookups in apply, even for data sources:
# https://github.com/JamesWoolfenden/pike/blob/v1.0.17/src/mapping/aws/data/iam/aws_iam_policy.json
# https://github.com/hashicorp/terraform-provider-aws/blob/v6.75.0/internal/service/iam/policy_data_source.go#L81-L116
# Terraform also refreshes existing resources on subsequent plans. Copy only
# reviewed read actions from apply, preserving each statement's resource scope.
def refresh_reads: [
  "iam:ListPolicies", "iam:GetPolicy", "iam:GetPolicyVersion",
  "iam:GetRole", "iam:ListAttachedRolePolicies", "iam:ListRolePolicies",
  "iam:GetUser", "iam:GetUserPolicy", "iam:ListAccessKeys",
  "lightsail:GetStaticIp", "lightsail:GetInstance", "lightsail:GetInstancePortStates",
  "ec2:DescribeVpcs", "ec2:DescribeVpcAttribute", "ec2:DescribeSubnets",
  "ec2:DescribeInternetGateways", "ec2:DescribeRouteTables", "ec2:DescribeSecurityGroups",
  "ecs:DescribeClusters", "ecs:DescribeServices", "ecs:ListTagsForResource",
  "elasticfilesystem:DescribeAccessPoints", "elasticfilesystem:DescribeBackupPolicy",
  "elasticfilesystem:DescribeFileSystems", "elasticfilesystem:DescribeLifecycleConfiguration",
  "elasticfilesystem:DescribeMountTargetSecurityGroups", "elasticfilesystem:ListTagsForResource",
  "lambda:GetPolicy", "lambda:ListVersionsByFunction",
  "logs:DescribeLogGroups", "logs:DescribeResourcePolicies", "logs:ListTagsForResource",
  "route53:GetQueryLoggingConfig", "route53:ListResourceRecordSets",
  "sns:GetTopicAttributes", "sns:ListTagsForResource", "sns:GetSubscriptionAttributes"
] | map(ascii_downcase);

# Pike supplies the actions; infra/resources.tf defines the allowed pairings.
# Terraform appends generated suffixes to the role and policy name prefixes.
def project_roles($arn): [
  {role: "task-execution", service: "ecs-tasks", policies: [
    "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
  ]},
  {role: "task-definition", service: "ecs-tasks", policies: [
    "\($arn):policy/mod-file-system-policy-*",
    "\($arn):policy/mod-ecs-exec-*"
  ]}
];

def scope_roles:
  if ($account | test("^[0-9]{12}$") | not) then error("Invalid minecraft-plan SSO account ID") else . end
  | "arn:aws:iam::\($account)" as $arn
  | ["iam:passrole", "iam:attachrolepolicy", "iam:detachrolepolicy"] as $scoped
  | [.Statement[].Action[] | ascii_downcase] as $actions
  | if ($scoped - $actions) != [] or any($actions[]; test("^(iam:.*[?*]|[*])"))
    then error("Review changed Pike IAM actions before generating the apply policy") else . end
  | .Statement |= map(
      .Action |= map(select(ascii_downcase as $a | $scoped | index($a) == null))
      | select(.Action != [])
    )
  | .Statement += [
      project_roles($arn)[] as $r
      | "\($arn):role/mod-\($r.role)-role-*" as $role
      | {Effect: "Allow", Action: ["iam:PassRole"], Resource: [$role],
         Condition: {StringEquals: {"iam:PassedToService": "\($r.service).amazonaws.com"}}},
        {Effect: "Allow", Action: ["iam:AttachRolePolicy", "iam:DetachRolePolicy"], Resource: [$role],
         Condition: {ArnLike: {"iam:PolicyARN": $r.policies}}}
    ];

# Pike 1.0.17 omits CreateRoute for the inline internet gateway route in
# infra/modules/vpc/resources.tf. Replacement tables get new IDs but retain Name.
def allow_public_routes:
  .Statement += [{
    Sid: "CreateMinecraftPublicRoutes",
    Effect: "Allow",
    Action: ["ec2:CreateRoute"],
    Resource: ["arn:aws:ec2:*:\($account):route-table/*"],
    Condition: {StringLike: {"ec2:ResourceTag/Name": "mod-public-route-table-*"}}
  }];

# Never grant the deployer access-key creation or policy changes on other users.
def scope_proxy:
  def proxy_action: test("^iam:.*(AccessKeys?|User|UserPolicy)$"; "i");
  .Statement |= [ .[] as $s |
    ($s | .Action |= map(select(proxy_action | not)) | select(.Action != [])),
    ($s | .Action |= map(select(proxy_action)) | select(.Action != [])
        | del(.Sid) | .Resource = ["arn:aws:iam::\($account):user/mod-proxy-*"])
  ];

# Pike omits the polling call used by the AWS provider's Lightsail waiter.
def allow_lightsail_wait:
  .Statement += [{
    Sid: "WaitForLightsailOperations",
    Effect: "Allow",
    Action: ["lightsail:GetOperation"],
    Resource: ["*"]
  }];

if $mode == "apply" then .apply | scope_roles | scope_proxy | allow_public_routes | allow_lightsail_wait
else
  [.plan.Statement[].Action[] | ascii_downcase] as $existing
  | (refresh_reads - $existing) as $extra
  | .plan.Statement += [
      .apply.Statement[] | select(.Effect == "Allow")
      | .Action |= map(select(ascii_downcase as $a | $extra | index($a)))
      | select(.Action != []) | .Sid = ("Refresh" + .Sid)
    ]
  | .plan
end
