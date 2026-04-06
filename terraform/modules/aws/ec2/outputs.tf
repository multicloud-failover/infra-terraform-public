output "security_group_id" {
  value = aws_security_group.mgmt_sg.id
}

output "instance_id" {
  value = aws_instance.mgmt.id
}

output "public_ip" {
  value = aws_instance.mgmt.public_ip
}

output "instance_role_arn" {
  description = "IAM role ARN used by the management EC2 instance"
  value       = aws_iam_role.mgmt_ec2.arn
}
