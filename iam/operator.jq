if (.instance_arn | strings | test("^arn:aws:ec2:[a-z0-9-]+:[0-9]{12}:instance/i-[0-9a-f]+$")) then .
else error("Apply the EC2 host first") end |
(.instance_arn | split(":")[4]) as $account |
{
  Version: "2012-10-17",
  Statement: [
    {Effect: "Allow", Action: "ec2:DescribeInstances", Resource: "*",
     Condition: {StringEquals: {"aws:RequestedRegion": .region}}},
    {Effect: "Allow", Action: "ssm:StartSession",
     Resource: [.instance_arn, "arn:aws:ssm:\(.region)::document/AWS-StartInteractiveCommand"]},
    {Effect: "Allow", Action: ["ssm:ResumeSession", "ssm:TerminateSession", "ssmmessages:OpenDataChannel"],
     Resource: "arn:aws:ssm:\(.region):\($account):session/${aws:userid}-*"}
  ]
}
