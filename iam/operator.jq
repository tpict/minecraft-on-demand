(.cluster | sub(":cluster/"; ":task/") + "/*") as $tasks |
{
  Version: "2012-10-17",
  Statement: [
    {Effect: "Allow", Action: "ecs:ListTasks", Resource: "*",
     Condition: {ArnEquals: {"ecs:cluster": .cluster}}},
    {Effect: "Allow", Action: "ecs:DescribeTasks", Resource: $tasks},
    {Effect: "Allow", Action: "ecs:ExecuteCommand",
     Resource: [.cluster, $tasks],
     Condition: {StringEquals: {"ecs:container-name": .container}}}
  ]
}
