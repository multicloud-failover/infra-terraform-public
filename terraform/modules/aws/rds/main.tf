resource "aws_security_group" "rds_sg" {
  name        = "${var.name_prefix}-rds-sg"
  description = "RDS MySQL security group"
  vpc_id      = var.vpc_id

  tags = {
    Name = "${var.name_prefix}-rds-sg"
  }
}

resource "aws_vpc_security_group_egress_rule" "rds_all_out" {
  security_group_id = aws_security_group.rds_sg.id

  cidr_ipv4   = "0.0.0.0/0"
  ip_protocol = "-1"
}

resource "aws_vpc_security_group_ingress_rule" "rds_from_sg" {
  for_each = var.allowed_sg_ids

  security_group_id            = aws_security_group.rds_sg.id
  referenced_security_group_id = each.value

  from_port   = 3306
  to_port     = 3306
  ip_protocol = "tcp"

  description = "MySQL from SG ${each.key}"
}

resource "aws_vpc_security_group_ingress_rule" "rds_from_cidr" {
  for_each = toset(var.allowed_cidr_blocks)

  security_group_id = aws_security_group.rds_sg.id
  cidr_ipv4         = each.value

  from_port   = 3306
  to_port     = 3306
  ip_protocol = "tcp"

  description = "MySQL from CIDR ${each.value}"
}

locals {
  db_parameter_group_name_input = try(trimspace(var.db_parameter_group_name), "")
  create_parameter_group        = var.create_db_parameter_group && local.db_parameter_group_name_input == ""
}

resource "aws_db_parameter_group" "mysql" {
  count       = local.create_parameter_group ? 1 : 0
  name_prefix = "${var.name_prefix}-mysql-"
  family      = var.db_parameter_group_family

  parameter {
    name         = "binlog_format"
    value        = var.db_binlog_format
    apply_method = "immediate"
  }

  parameter {
    name         = "binlog_row_image"
    value        = var.db_binlog_row_image
    apply_method = "immediate"
  }

  lifecycle {
    create_before_destroy = true
  }
}

# Encrypted MySQL instance with backups retained
resource "aws_db_instance" "mysql" {
  identifier = "${var.name_prefix}-mysql"

  engine         = "mysql"
  engine_version = var.db_engine_version

  instance_class    = var.db_instance_class
  allocated_storage = 20

  db_name  = var.db_name
  username = var.db_username
  password = var.db_password

  db_subnet_group_name   = var.db_subnet_group_name
  vpc_security_group_ids = [aws_security_group.rds_sg.id]

  multi_az                   = false
  publicly_accessible        = false
  storage_type               = "gp3"
  storage_encrypted          = true
  backup_retention_period    = var.backup_retention_period
  auto_minor_version_upgrade = var.auto_minor_version_upgrade
  copy_tags_to_snapshot      = true

  deletion_protection  = false
  skip_final_snapshot  = true
  apply_immediately    = true
  parameter_group_name = local.db_parameter_group_name_input != "" ? var.db_parameter_group_name : try(aws_db_parameter_group.mysql[0].name, null)

  tags = {
    Name = "${var.name_prefix}-rds"
  }
}
