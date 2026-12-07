# A one-off batch job that deploy.sh runs before it registers a project's job.
# It copies the project's NOMAD_SECRET_ values from a nomad var into the consul kv key [SLUG].
# The project's `http` task reads that key into its environment each time it starts.
# deploy.sh writes the nomad var, runs this job, waits for it to finish, then clears the var and
# purges this job.  So the secrets are in the nomad var only while this job runs.

variable "SLUG" {
  # deploy.sh sets this, via NOMAD_VAR_SLUG
  type = string
}

variable "NAMESPACE" {
  type    = string
  default = "default"
}

# deploy.sh replaces NOMAD_VAR_SLUG in the job name with the project's slug.
# GitLab slugs never contain `_`, so this name can't be a project's job.
job "NOMAD_VAR_SLUG_secrets-sync" {
  datacenters = ["dc1"]
  namespace   = var.NAMESPACE
  type        = "batch"

  constraint {
    attribute = "${attr.consul.version}"
    operator  = "is_set"
  }

  # A new value for each deploy, so nomad starts a new allocation even if this job still exists.
  meta {
    run = uuidv4()
  }

  group "sync" {
    # Fail at once, so deploy.sh reports the failure instead of waiting on retries.
    restart {
      attempts = 0
      mode     = "fail"
    }
    reschedule {
      attempts  = 0
      unlimited = false
    }

    task "sync" {
      driver = "raw_exec"

      # A job can read the nomad vars under its own name, so deploy.sh writes the secrets there.
      template {
        data        = "{{ with nomadVar \"nomad/jobs/${var.SLUG}_secrets-sync\" }}{{ .secrets }}{{ end }}"
        destination = "secrets/kv.env"
      }

      template {
        data        = <<EOF
#!/bin/bash
set -e
if [ ! -s secrets/kv.env ] || [ "$(cat secrets/kv.env)" = moved-to-consul-kv ]; then
  echo "✗ No secrets found in nomad var nomad/jobs/${var.SLUG}_secrets-sync (empty, or already cleared by an overlapping deploy)" >&2
  exit 1
fi
consul kv put ${var.SLUG} @secrets/kv.env
echo "✓ Synced secrets to consul kv"
EOF
        destination = "local/sync.sh"
        perms       = "755"
      }

      config {
        command = "/bin/bash"
        args    = ["local/sync.sh"]
      }

      resources {
        cpu    = 100
        memory = 64
      }
    }
  }
}
