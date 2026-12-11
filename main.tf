data "aws_caller_identity" "current" {}

resource "random_uuid" "suffix" {
}

locals {
  suffix                     = coalesce(lower(var.unique_suffix), lower(substr(random_uuid.suffix.id, 0, 5))) # Certain resources (subnet group, rds) require all lowercase names
  uploads_bucket_url         = "https://${module.s3.uploads_bucket_name}.s3.${var.region}.${data.aws_partition.current.dns_suffix}"
  database_url               = var.create_database ? module.rds[0].database_url : ""
  database_read_only_url     = var.create_database ? module.rds[0].database_read_only_url : ""
  database_iam_url           = var.create_database && var.rds_iam_username != null ? module.rds[0].database_iam_url : ""
  database_iam_read_only_url = var.create_database && var.rds_iam_username != null ? module.rds[0].database_iam_read_only_url : ""
  flows_database_url         = var.create_database ? module.rds[0].flows_database_url : ""
  kms_arn                    = coalesce(var.kms_arn, module.kms.key_arn)
}

module "kms" {
  source = "./modules/kms"

  create_deploy_keys = var.kms_arn == null
  create_flows_key   = var.enable_flows

  region                        = var.region
  account_id                    = data.aws_caller_identity.current.account_id
  master_key_multi_regional     = var.kms_master_key_multi_regional
  encryption_key_multi_regional = var.kms_encryption_key_multi_regional
  jwt_key_multi_regional        = var.kms_jwt_key_multi_regional
}

moved {
  from = module.kms[0]
  to   = module.kms
}

module "ecr" {
  source = "./modules/ecr"
  count  = var.create_container_registry ? 1 : 0

  region                     = var.region
  kms_key_arn                = local.kms_arn
  suffix                     = local.suffix
  number_of_images_to_retain = var.number_of_images_to_retain
  ecr_force_delete           = var.ecr_force_delete
  backend_repository_name    = var.backend_ecr_repository_name
  launcher_repository_name   = var.launcher_ecr_repository_name
  create_flows_repositories  = var.enable_flows
}

moved {
  from = module.ecr
  to   = module.ecr[0]
}

module "network" {
  source = "./modules/network"
  count  = var.create_vpc ? 1 : 0

  region                     = var.region
  suffix                     = local.suffix
  create_database            = var.create_database
  create_vcs_gateway         = var.create_vcs_gateway
  vpc_cidr_block             = var.vpc_cidr_block
  enable_dns_hostnames       = var.enable_dns_hostnames
  public_subnet_cidr_blocks  = var.public_subnet_cidr_blocks
  public_subnet_tags         = var.public_subnet_tags
  private_subnet_tags        = var.private_subnet_tags
  private_subnet_cidr_blocks = var.private_subnet_cidr_blocks
  security_group_names       = var.security_group_names
}

module "rds" {
  source = "./modules/rds"
  count  = var.create_database ? 1 : 0

  region = var.region
  suffix = local.suffix

  postgres_engine_version                   = var.rds_engine_version
  postgres_allow_auto_minor_version_upgrade = var.rds_allow_auto_minor_version_upgrade

  engine_mode                        = var.rds_engine_mode
  serverlessv2_scaling_configuration = var.rds_serverlessv2_scaling_configuration

  parameter_group_name        = var.rds_parameter_group_name
  parameter_group_description = var.rds_parameter_group_description
  subnet_group_name           = var.rds_subnet_group_name
  regional_cluster_identifier = var.rds_regional_cluster_identifier

  global_cluster_identifier     = var.rds_global_cluster_identifier
  is_global_secondary           = var.rds_is_global_secondary
  replication_source_identifier = var.rds_replication_source_identifier

  db_username         = var.rds_username
  iam_username        = var.rds_iam_username
  password_sm_arn     = var.rds_password_sm_arn
  snapshot_identifier = var.rds_snapshot_identifier

  instance_configuration          = var.rds_instance_configuration
  performance_insights            = var.rds_performance_insights
  enabled_cloudwatch_logs_exports = var.rds_enabled_cloudwatch_logs_exports
  monitoring                      = var.rds_monitoring

  availability_zones = var.availability_zones

  cluster_parameters     = var.rds_cluster_parameters
  secret_replica_regions = var.rds_secret_replica_regions
  cluster_tags           = var.rds_cluster_tags

  db_delete_protection_enabled = var.rds_delete_protection_enabled
  backup_retention_period      = var.rds_backup_retention_period
  preferred_backup_window      = var.rds_preferred_backup_window
  apply_immediately            = var.rds_apply_immediately
  enable_http_endpoint         = var.rds_enable_http_endpoint

  subnet_ids         = length(coalesce(var.rds_subnet_ids, [])) > 0 ? var.rds_subnet_ids : values(module.network[0].private_subnet_ids)
  security_group_ids = length(coalesce(var.rds_security_group_ids, [])) > 0 ? var.rds_security_group_ids : [module.network[0].database_security_group_id]

  kms_key_arn = local.kms_arn
}

module "s3" {
  source     = "./modules/s3"
  depends_on = [module.kms]

  suffix = local.suffix
  region = var.region

  create_flows_bucket = var.enable_flows
  flows_kms_key_arn   = module.kms.flows_key_arn

  bucket_configuration               = var.s3_bucket_configuration
  noncurrent_version_expiration_days = var.s3_noncurrent_version_expiration_days
  enable_public_access_block_on_s3   = var.enable_public_access_block_on_s3
  kms_master_key_arn                 = local.kms_arn
  cors_hostname                      = var.website_endpoint
  retain_on_destroy                  = var.s3_retain_on_destroy
}

module "sqs" {
  source = "./modules/sqs"
  count  = var.create_sqs ? 1 : 0

  kms_master_key_arn = local.kms_arn
  mqtt_broker_type   = var.mqtt_broker_type
  region             = var.region
}
