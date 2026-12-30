local addMixin = (import 'kube-prometheus/lib/mixin.libsonnet');

// Dashboard keys become Kubernetes object names in the generated Grafana
// manifests ("grafana-dashboard-" + key without extension), so they must be
// valid RFC 1123 labels. Some upstream mixins ship keys containing uppercase
// letters (cilium-L3-policy.json) or underscores (redis_overview), so
// normalise every key to lowercase alphanumerics, '-' and '.'.
local sanitizeDashboardName(name) =
  local lower = std.asciiLower(std.strReplace(name, '_', '-'));
  local invalid = std.join('', [
    c
    for c in std.stringChars(lower)
    if !std.member(['_', '.', '-'], c) && !(c >= 'a' && c <= 'z') && !(c >= '0' && c <= '9')
  ]);
  if invalid == '' then lower else std.strReplace(lower, invalid, '-');

local sanitizeDashboards(dashboards) = {
  [sanitizeDashboardName(name)]: dashboards[name]
  for name in std.objectFields(dashboards)
};

local corednsMixin = addMixin({
  name: 'coredns',
  mixin: (import 'coredns-mixin/mixin.libsonnet') + {
    _config+: {},  // mixin configuration object
  },
});
local mysqldMixin = addMixin({
  name: 'mysqld',
  mixin: (import 'mysqld-mixin/mixin.libsonnet') + {
    _config+: {},  // mixin configuration object
    // We run MariaDB (via mariadb-operator) with prom/mysqld-exporter, not a
    // Galera cluster, so the Galera alert group (wsrep_* metrics) does not
    // apply. Keep the general MySQLdAlerts and the mysql-overview dashboard.
    prometheusAlerts+:: {
      groups: std.filter(
        function(group) group.name != 'GaleraAlerts',
        super.groups,
      ),
    },
  },
});
/*local postgresMixin = addMixin({
  name: 'postgres',
  mixin: (import 'postgres_mixin/mixin.libsonnet') + {
    _config+: {},  // mixin configuration object
  },
});*/
local elasticsearchMixin = addMixin({
  name: 'elasticsearch',
  mixin: (import 'elasticsearch-mixin/mixin.libsonnet') + {
    _config+: {},  // mixin configuration object
  },
});
local etcdMixin = addMixin({
  name: 'etcd',
  mixin: (import 'mixin/mixin.libsonnet') + {
    _config+: {},  // mixin configuration object
  },
});
local argocdMixin = addMixin({
  name: 'argocd',
  mixin: (import 'argo-cd-mixin/mixin.libsonnet') + {
    // Grafana dashboard datasource name used by the mixin.
    _config+:: {
      datasourceName: 'default',
    },
  },
});
local traefikMixin = addMixin({
  name: 'traefik',
  mixin: (import 'traefik-mixin/mixin.libsonnet') + {
    _config+: {},  // mixin configuration object
  },
});
local redisMixin = addMixin({
  name: 'redis',
  mixin: (import 'redis-mixin/mixin.libsonnet') + {
    _config+:: {
      datasource: 'default',
    },
  },
});
local ciliumMixin = addMixin({
  name: 'cilium',
  mixin: (import 'cilium-enterprise-mixin/mixin.libsonnet') + {
    _config+: {},  // mixin configuration object
  },
});
local envoyMixin = addMixin({
  name: 'envoy',
  mixin: (import 'envoy-mixin/mixin.libsonnet') + {
    _config+: {},  // mixin configuration object
  },
});
local certManagerMixin = addMixin({
  name: 'cert-manager',
  mixin: (import 'cert-manager-mixin/mixin.libsonnet') + {
    _config+:: {
      // Alert annotations link to the in-cluster Grafana. Overridden per domain below.
      grafanaExternalUrl: 'https://monitoring.tdude.co',
      grafanaExternalUrlEnabled: true,
    },
  },
});

{
  coredns: corednsMixin,
  mysqld: mysqldMixin,
  elasticsearch: elasticsearchMixin,
  etcd: etcdMixin,
  argocd: argocdMixin,
  traefik: traefikMixin,
  redis: redisMixin,
  cilium: ciliumMixin,
  envoy: envoyMixin,
  certManager: certManagerMixin,

  // every dashboard of the given mixins, under names Kubernetes accepts
  dashboards(mixins):: sanitizeDashboards(
    std.foldl(function(all, mixin) all + mixin.grafanaDashboards, mixins, {})
  ),
}
