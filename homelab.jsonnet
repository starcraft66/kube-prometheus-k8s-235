// The homelab clusters (235 and 305-1700)
local ingress(name, namespace, hosts, rules, authenticated, domain) = {
  apiVersion: 'networking.k8s.io/v1',
  kind: 'Ingress',
  metadata: {
    name: name,
    namespace: namespace,
    annotations: {
      'cert-manager.io/cluster-issuer': 'letsencrypt-prod',
      'traefik.ingress.kubernetes.io/router.tls': 'true',
    } + (if authenticated then { 'traefik.ingress.kubernetes.io/router.middlewares': 'traefik-forward-auth@kubernetescrd' } else {}),
  },
  spec: {
    ingressClassName: 'traefik',
    tls: [{
      hosts: hosts,
      secretName: std.strReplace(domain, '.', '-') + '-tls',
    }],
    rules: rules,
  },
};

local common = import 'lib/common.libsonnet';
local mixins = import 'lib/mixins.libsonnet';
local render = import 'lib/render.libsonnet';

local dashboards = [
  mixins.coredns, mixins.mysqld, mixins.elasticsearch, mixins.etcd, mixins.argocd,
  mixins.traefik, mixins.redis, mixins.cilium, mixins.envoy, mixins.certManager,
];

local kp = function(domain)
  common(domain, { name: 'traefik', namespace: 'traefik' }, dashboards, prometheusClients=['pyrra']) +
  (import 'kube-prometheus/addons/pyrra.libsonnet') +
  {
    kubeStateMetrics+: {
      deployment+: {
        spec+: {
          template+: {
            spec+: {
              # allowlist some node labels used in alert rules
              # Format:
              # https://github.com/prometheus-community/helm-charts/blob/019442a590178d1f1fa948c7042cd0f56ef7cf57/charts/kube-state-metrics/values.yaml#L345-L352
              containers: [
                super.containers[0] + {
                  args: super.args + [
                    '--metric-labels-allowlist=nodes=[kubevirt.io/schedulable]',
                  ],
                },
              ] + super.containers[1:],
            },
          },
        },
      },
    },
  } +
  // Fix le label normalization for Prometheus 3.x (le="5" -> le="5.0")
  // See: https://prometheus.io/docs/prometheus/latest/migration/#le-and-quantile-label-values
  {
    pyrra+: {
      'slo-apiserver-read-cluster-latency'+: {
        spec+: {
          indicator+: {
            latency+: {
              success+: {
                metric: 'apiserver_request_duration_seconds_bucket{component="apiserver",scope=~"cluster|",verb=~"LIST|GET",le="5.0"}',
              },
            },
          },
        },
      },
      'slo-apiserver-read-namespace-latency'+: {
        spec+: {
          indicator+: {
            latency+: {
              success+: {
                metric: 'apiserver_request_duration_seconds_bucket{component="apiserver",scope=~"namespace|",verb=~"LIST|GET",le="5.0"}',
              },
            },
          },
        },
      },
    },
  } +
  {
    values+:: {
      common+: {
        platform: 'kubespray',
      },
      grafana+: {
        config+: {
          sections+: {
            'auth.gitlab'+: {
              enabled: true,
              allow_sign_up: true,
              scopes: 'read_api',
              auth_url: 'https://git.tdude.co/oauth/authorize',
              token_url: 'https://git.tdude.co/oauth/token',
              api_url: 'https://git.tdude.co/api/v4',
              allowed_groups: 'tdude',
              role_attribution_path: @'is_admin && ''Admin'' || ''Viewer'''
            },
          },
        },
      },
    },

    prometheus+: {
      prometheus+: {
        spec+: {
          retention: '180d',
          storage: {
            volumeClaimTemplate: {
              apiVersion: 'v1',
              kind: 'PersistentVolumeClaim',
              spec: {
                accessModes: ['ReadWriteOnce'],
                resources: { requests: { storage: '100Gi' } },
              },
            },
          },
        },
      },
    },

    ingress+: {
      grafana: ingress('grafana', $.values.common.namespace, [], [{
        host: 'monitoring.' + domain,
        http: {
          paths: [{
            path: '/',
            pathType: 'Prefix',
            backend: {
              service: {
                name: 'grafana',
                port: {
                  name: 'http',
                },
              },
            },
          }],
        },
      }], false, domain),
      backend: ingress('backend', $.values.common.namespace, ['pyrra.monitoring.' + domain, 'prometheus.monitoring.' + domain, 'alertmanager.monitoring.' + domain, 'monitoring.' + domain], [
        {
          host: 'pyrra.monitoring.' + domain,
          http: {
            paths: [{
              path: '/',
              pathType: 'Prefix',
              backend: {
                service: {
                  name: 'pyrra-api',
                  port: {
                    name: 'http',
                  },
                },
              },
            }],
          },
        },
        {
          host: 'alertmanager.monitoring.' + domain,
          http: {
            paths: [{
              path: '/',
              pathType: 'Prefix',
              backend: {
                service: {
                  name: 'alertmanager-main',
                  port: {
                    name: 'web',
                  },
                },
              },
            }],
          },
        },
        {
          host: 'prometheus.monitoring.' + domain,
          http: {
            paths: [{
              path: '/',
              pathType: 'Prefix',
              backend: {
                service: {
                  name: 'prometheus-k8s',
                  port: {
                    name: 'web',
                  },
                },
              },
            }],
          },
        },
      ], true, domain),
    },
  };

function(domain)
  local kpd = kp(domain);
  render.withKustomization(
    render.core(kpd) +
    { 'setup/pyrra-slo-CustomResourceDefinition': kpd.pyrra.crd } +
    { ['pyrra-' + name]: kpd.pyrra[name] for name in std.objectFields(kpd.pyrra) if name != 'crd' } +
    { [name + '-ingress']: kpd.ingress[name] for name in std.objectFields(kpd.ingress) } +
    render.mixinRules({
      elasticsearch: mixins.elasticsearch,
      etcd: mixins.etcd,
      mysqld: mixins.mysqld,
      argocd: mixins.argocd,
      traefik: mixins.traefik,
      cilium: mixins.cilium,
      'cert-manager': mixins.certManager,
    })
  )
