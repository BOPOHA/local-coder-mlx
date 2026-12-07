include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "envcommon" {
  path   = "${get_repo_root()}/_envcommon/cloudfront/wordpress-siteground.hcl"
  expose = true
}