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
  "iam:GetRolePolicy", "iam:GetInstanceProfile", "iam:ListInstanceProfilesForRole",
  "dlm:GetLifecyclePolicy", "dlm:ListTagsForResource",
  "logs:DescribeLogGroups", "logs:DescribeResourcePolicies", "logs:ListTagsForResource",
  "route53:GetQueryLoggingConfig", "route53:ListResourceRecordSets",
  "sns:GetTopicAttributes", "sns:ListTagsForResource", "sns:GetSubscriptionAttributes",
  "s3:GetObjectTagging"
] | map(ascii_downcase);

# Each role has one AWS service and a list of policies it may use.
def project_roles($arn): [
  {role: "minecraft", service: "ec2", policies: [
    "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
  ]},
  {role: "snapshots", service: "dlm", policies: [
    "arn:aws:iam::aws:policy/service-role/AWSDataLifecycleManagerServiceRole"
  ]}
];

def scope_roles:
  if ($account | test("^[0-9]{12}$") | not) then error("Invalid minecraft-plan SSO account ID") else . end
  | "arn:aws:iam::\($account)" as $arn
  | ["iam:passrole", "iam:attachrolepolicy", "iam:detachrolepolicy"] as $scoped
  | [.Statement[].Action[] | ascii_downcase] as $actions
  | if ($scoped - $actions) != [] or any($actions[]; test("^(iam:.*[?*]|[*])"))
    then error("Review changed Pike IAM actions before generating the apply policy") else . end
  # Remove broad grants before adding the per-role rules below.
  | .Statement |= map(
      .Action |= map(select(ascii_downcase as $a | $scoped | index($a) == null))
      | select(.Action != [])
    )
  # Split mixed statements so the role restrictions apply only to IAM actions.
  | .Statement |= [.[] as $s |
      ($s | .Action |= map(select(test("^iam:";"i") | not)) | select(.Action != [])),
      ($s | .Action |= map(select(test("^iam:";"i"))) | select(.Action != [])
          | .Resource = ["\($arn):role/mod-minecraft-role-*", "\($arn):role/mod-snapshots-role-*", "\($arn):instance-profile/mod-minecraft-profile-*"])
    ]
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

# Terraform checks whether Lightsail has finished each operation.
def allow_lightsail_wait:
  .Statement += [{
    Sid: "WaitForLightsailOperations",
    Effect: "Allow",
    Action: ["lightsail:GetOperation"],
    Resource: ["*"]
  }];

# Pike can't infer runtime diagnostics from Terraform. Only the plan role needs them.
def allow_server_diagnostics:
  .Statement += [
    {Sid: "ReadPerformanceMetrics", Effect: "Allow",
     Action: ["cloudwatch:GetMetricData", "cloudwatch:GetMetricStatistics"], Resource: ["*"]},
    {Sid: "FilterMinecraftServerLogs", Effect: "Allow",
     Action: ["logs:FilterLogEvents"], Resource: ["arn:aws:logs:*:*:log-group:mod-server-logs-*:*"]}
  ];

def discovery:
  .Statement += [{Effect: "Allow", Resource: ["*"], Action: [
    "ec2:DescribeInstances", "ec2:DescribeInstanceTypes", "ec2:DescribeInstanceAttribute",
    "ec2:DescribeInstanceCreditSpecifications", "ec2:DescribeInstanceTypeOfferings",
    "ec2:DescribeAvailabilityZones", "ec2:DescribeImages", "ec2:DescribeNetworkInterfaces",
    "ec2:DescribeVolumes", "ec2:DescribeVolumesModifications", "ec2:DescribeVolumeAttribute",
    "ec2:DescribeSnapshots", "ec2:DescribeTags", "ec2:DescribeInstanceStatus",
    "servicequotas:GetServiceQuota", "dlm:GetLifecyclePolicies"
  ]}];

# Pike emits wildcard S3 grants. Restrict them to the build bucket and binaries.
def scope_builds:
  .Statement |= [.[] as $s |
    ($s | .Action |= map(select(startswith("s3:") | not)) | select(.Action != [])),
    ($s | .Action |= map(select(startswith("s3:"))) | select(.Action != [])
        | del(.Sid) | .Action |= (if index("s3:PutObject") then . + ["s3:PutObjectTagging", "s3:DeleteObjectTagging"] | unique else . end)
        | .Resource = ["arn:aws:s3:::mod-lazymc-*", "arn:aws:s3:::mod-lazymc-*/lazymc/*"])
  ];

# Don't let Pike's wildcard Parameter Store grants expose unrelated secrets.
def scope_floodgate:
  .Statement |= map(.Action |= map(select(startswith("ssm:") | not)) | select(.Action != []))
  | .Statement += [{Effect: "Allow", Action: ["ssm:DescribeParameters"], Resource: ["*"]},
    {Effect: "Allow", Action: ["ssm:GetParameter", "ssm:ListTagsForResource"],
      Resource: ["arn:aws:ssm:*:\(if $account == "" then "*" else $account end):parameter/mod-proxy-*/xbox-login"]},
    {Effect: "Allow",
      Resource: ["arn:aws:ssm:*:\(if $account == "" then "*" else $account end):parameter/mod-proxy-*/floodgate"],
      Action: (["ssm:GetParameter", "ssm:ListTagsForResource"] +
        (if $mode == "apply" then ["ssm:PutParameter", "ssm:DeleteParameter", "ssm:AddTagsToResource", "ssm:RemoveTagsFromResource"] else [] end))}];

# Only the proxy needs the account cache contents.
def scope_xbox:
  .Statement |= map(.Action |= map(select(startswith("secretsmanager:") | not)) | select(.Action != []))
  | .Statement += [{Effect: "Allow",
      Resource: ["arn:aws:secretsmanager:*:\(if $account == "" then "*" else $account end):secret:mod-proxy-*-xbox-*"],
      Action: (["secretsmanager:DescribeSecret", "secretsmanager:GetResourcePolicy"] +
        (if $mode == "apply" then ["secretsmanager:CreateSecret", "secretsmanager:DeleteSecret", "secretsmanager:TagResource", "secretsmanager:UntagResource"] else [] end))}];

if $mode == "apply" then .apply | scope_roles | scope_proxy | allow_public_routes | allow_lightsail_wait | discovery | scope_builds | scope_floodgate | scope_xbox
else
  [.plan.Statement[].Action[] | ascii_downcase] as $existing
  | (refresh_reads - $existing) as $extra
  | .plan.Statement += [
      .apply.Statement[] | select(.Effect == "Allow")
      | .Action |= map(select(ascii_downcase as $a | $extra | index($a)))
      | select(.Action != []) | .Sid = ("Refresh" + .Sid)
    ]
  | .plan | allow_server_diagnostics | discovery | scope_builds | scope_floodgate | scope_xbox
end
# Pike infers DynamoDB locking from the S3 backend. This root uses only
# native S3 locks and has no DynamoDB resources.
| .Statement |= map(.Action |= map(select(startswith("dynamodb:") | not)) | select(.Action != []))
| "arn:aws:s3:::terraform-state-\($account)" as $bucket
| "\($bucket)/mod/terraform.tfstate" as $state
| .Statement += [
    {Sid: "ListStatePrefix", Effect: "Allow", Action: ["s3:ListBucket"], Resource: [$bucket],
     Condition: {StringLike: {"s3:prefix": "mod/*"}}},
    {Sid: "TerraformState", Effect: "Allow", Resource: [$state],
     Action: (if $mode == "apply" then ["s3:GetObject", "s3:PutObject"] else ["s3:GetObject"] end)},
    {Sid: "ManageStateLock", Effect: "Allow", Resource: ["\($state).tflock"],
     Action: ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]}
  ]
