local filterAlerts = import 'filter-alerts.libsonnet';

local proxyRule(proxy, port, extraPods=[]) = {
  from: [
    {
      podSelector: { matchLabels: { 'app.kubernetes.io/name': proxy.name } },
      namespaceSelector: { matchLabels: { 'kubernetes.io/metadata.name': proxy.namespace } },
    },
  ] + [{ podSelector: { matchLabels: { 'app.kubernetes.io/name': pod } } } for pod in extraPods],
  ports: [{ port: port, protocol: 'TCP' }],
};

local allow(rule) = { networkPolicy+: { spec+: { ingress+: [rule] } } };

// What every cluster shares. proxy is the ingress controller in front of the UIs.
function(domain, proxy, mixins, prometheusClients=[])
  (import 'kube-prometheus/main.libsonnet') +
  (import 'kube-prometheus/addons/all-namespaces.libsonnet') +
  {
    prometheus+: allow(proxyRule(proxy, 9090, prometheusClients)),
    alertmanager+: allow(proxyRule(proxy, 9093)),
    grafana+: allow(proxyRule(proxy, 3000)),
  } +
  {
    values+:: {
      common+: {
        namespace: 'monitoring',
      },
      grafana+: {
        plugins: [],
        resources+: {
          requests: { cpu: '150m', memory: '256Mi' },
          limits: { memory: '1Gi' },
        },
        dashboards+: (import 'mixins.libsonnet').dashboards(mixins),
        config+: {
          sections+: {
            analytics+: {
              reporting_enabled: false,
            },
            'auth.anonymous'+: {
              enabled: false,
            },
            'auth.basic'+: {
              enabled: false,
            },
            server+: {
              domain: 'monitoring.' + domain,
              root_url: 'https://monitoring.' + domain,
            },
            users+: {
              allow_sign_up: false,
              auto_assign_org: true,
              auto_assign_org_role: 'Viewer',
            },
          },
        },
      },
      alertmanager+: {
        // The Discord webhook is not mounted into Alertmanager: the receiver is
        // defined in an AlertmanagerConfig CR (infra repo) which references the
        // secret via apiURL.secretKeyRef, so the operator resolves it to a
        // literal webhook_url. webhook_url_file is not supported by the
        // operator's alertmanager config schema.
        config: |||
          global:
            resolve_timeout: 1m

          inhibit_rules:
            - source_matchers: ['severity = critical']
              target_matchers: ['severity =~ warning|info']
              equal: ['namespace', 'alertname']
            - source_matchers: ['severity = warning']
              target_matchers: ['severity = info']
              equal: ['namespace', 'alertname']
            - source_matchers: ['alertname = InfoInhibitor']
              target_matchers: ['severity = info']
              equal: ['namespace']

          route:
            group_by: ['job']
            group_wait: 30s
            group_interval: 5m
            repeat_interval: 4h

            # Default receiver. Notifications are delivered by an
            # AlertmanagerConfig CR, whose routes are prepended and continue
            # into these routes.
            receiver: 'null'

            # Different routes
            routes:
            - match:
                alertname: Watchdog
              receiver: 'null'
            - match:
                alertname: InfoInhibitor
              receiver: 'null'
            - match:
                severity: info
              receiver: 'null'

          receivers:
            - name: 'null'
        |||,
      },
    },

    kubernetesControlPlane+: {
      prometheusRule+: filterAlerts([
        // Some digital ocean problem that can't be explained
        // 'KubeAPIErrorBudgetBurn',
        // The cluster is purposely too small to tolerate node failure
        // 'KubeCPUOvercommit',
        // The cluster is purposely too small to tolerate node failure
        // 'KubeMemoryOvercommit',
        // Causing too much noise
        'CPUThrottlingHigh',
      ]),
    },

    prometheus+: {
      prometheus+: {
        spec+: {
          externalUrl: 'https://prometheus.monitoring.' + domain,
        },
      },
    },
  }
