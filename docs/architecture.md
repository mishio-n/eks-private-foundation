# 構成の詳細

### 基盤機能・アドオンの管理

この構成は Auto Mode ノードのみを使用します。以下は同じ仕組みで一括インストールするアドオン群ではなく、それぞれ管理主体と設定方法が異なります。

| 機能／コンポーネント | 管理主体・現在の状態 | この構成で管理する設定 |
| --- | --- | --- |
| Pod ネットワーク（VPC CNI 相当） | Auto Mode 内蔵。`vpc-cni` アドオンは作成しない | VPC、サブネット、SG。追加のネットワーク設定は NodeClass で管理 |
| Service ネットワーク（kube-proxy 相当） | Auto Mode 内蔵。`kube-proxy` アドオンは作成しない | アプリ導入時に Service を個別定義 |
| クラスター DNS（CoreDNS 相当） | Auto Mode 内蔵。`coredns` アドオンは作成しない | アプリ側の DNS 要件と名前解決を個別確認 |
| Pod Identity Agent | Auto Mode 内蔵。`eks-pod-identity-agent` アドオンは作成しない | `eks-auth` エンドポイント。アプリ用 IAM ロールと Pod Identity Association は導入時に個別定義 |
| EBS CSI 機能 | Auto Mode 内蔵。`aws-ebs-csi-driver` アドオンは作成しない | `eks.tf` の `storage_config` と IAM 権限。StorageClass／PVC は導入時に個別定義 |
| ロードバランサー制御 | Auto Mode 内蔵。AWS Load Balancer Controller は別途インストールしない | `eks.tf` の `elastic_load_balancing` と IAM 権限。Service／Ingress 等は導入時に個別定義 |
| ノードの自動増減 | Auto Mode 内蔵。Cluster Autoscaler／Karpenter は別途インストールしない | `eks.tf` の `compute_config`。詳細な制約はカスタム NodePool で管理 |
| CloudWatch Observability | 個別の EKS アドオンとして導入 | `addons_cloudwatch_observability.tf` でバージョン、収集設定、Pod Identity、IAM、ログ保持と依存関係を管理 |

Auto Mode の内蔵機能は `aws_eks_addon` のバージョン管理対象ではありません。compute・EBS・LB の有効化は EKS API の要件により同時に設定します。機能を有効にするだけでは、アプリ用の PVC や LB は要求しません。[Auto Mode と EKS アドオンの関係](https://docs.aws.amazon.com/eks/latest/userguide/eks-add-ons.html) を参照してください。

今後 Terraform で導入する EKS アドオンは、アドオンごとに明示的な `aws_eks_addon` リソースを定義します。各アドオンのバージョン、`configuration_values`、Pod Identity／IAM 権限、依存関係、更新時の競合解決方針を個別に指定し、導入前に対象 Kubernetes バージョンと Auto Mode への対応を確認します。共通の `for_each` と一律設定で異なるアドオンの要件を隠さない方針です。

Managed Node Group や Fargate を将来混在させる場合は、必要なアドオンをコンピュート種別ごとに再評価します。この表の「作成しない」は Auto Mode 専用構成に対する判断です。

### CloudWatch Observability

`addons_cloudwatch_observability.tf` の `aws_eks_addon.cloudwatch_observability` で個別に管理します。

| 項目 | 設定 |
| --- | --- |
| バージョン | `v8.0.1-eksbuild.1` に固定。2026-11-29 に東京リージョン・Kubernetes `1.37`・`computeTypes: auto` への対応を EKS API で確認 |
| メトリクス | OTel Container Insights を有効化。Classic は無効化し、二重収集を避ける。kube-state-metrics と node-exporter を有効化 |
| 収集エージェント | ノード用 `cloudwatch-agent` と、API server／kube-state-metrics 用 `cloudwatch-agent-cluster-scraper` を明示的に構成 |
| ログ | Fluent Bit による application／dataplane／host ログ。OTel 側のログ収集は無効化し、二重送信を避ける。Classic 用 performance ロググループは作成しない |
| 初期保持期間 | 全 3 ロググループを 7 日保持。`cloudwatch_log_retention_days` で変更可能。メトリクスの保持期間とは別 |
| 認証 | `amazon-cloudwatch/cloudwatch-agent` に専用 Pod Identity ロールを関連付け。CloudWatch Agent と Fluent Bit が使用 |
| IAM | 専用ロールに AWS 推奨の `CloudWatchAgentServerPolicy`。信頼ポリシーは対象クラスター・名前空間・ServiceAccount に限定。ノードロールには付与しない |
| 通信 | `logs`／`monitoring` エンドポイントを 2 AZ に追加。認証には既存の `eks-auth`、EC2 メタデータ照会には既存の `ec2` を使用 |
| 無効な収集機能 | Application Signals と自動計装、アプリ向け OTLP 受信、ServiceMonitor／PodMonitor 収集、solutions による追加コンポーネント収集、GPU／Neuron の追加収集 |
| 競合解決 | 作成時は `NONE` で競合を検出。更新時は `OVERWRITE` で Terraform の設定を正とする |

ロググループはエージェント起動前に Terraform で作成し、無期限保持を避けます。AWS 標準の保存時暗号化を使用します。ロググループも Terraform の管理対象であり、`terraform destroy` はログを含めて削除します。既存の同名グループがある場合は、適用前に Terraform に import してください。

監視用 Pod の EC2／EBS・Auto Mode 料金、CloudWatch のログ取り込み・保存・メトリクス料金、追加するインターフェースエンドポイント 2 種類 × 2 AZ の料金が発生します。保持日数の短縮では、ログ取り込み料金やメトリクス料金は減りません。Application Signals／トレース収集を有効化する場合は、IAM と `xray` などの通信経路も再評価します。

`otlp.enabled = false` はアプリからの OTLP 受信を無効化する設定であり、OTel Container Insights 自身のメトリクス送信は止めません。OTel 方式のメトリクス料金は取り込み容量に依存するため、Classic より必ず安くなるという前提にはしません。

バージョン更新前には、次の API で対象 Kubernetes バージョンへの対応、`computeTypes` に `auto` が含まれること、設定スキーマと Pod Identity の ServiceAccount を確認します。設定キーは v8 用であり、変数だけ変えてメジャーバージョンを上げない方針です。

```bash
aws eks describe-addon-versions --region ap-northeast-1 \
  --addon-name amazon-cloudwatch-observability --kubernetes-version 1.37
aws eks describe-addon-configuration --region ap-northeast-1 \
  --addon-name amazon-cloudwatch-observability --addon-version v8.0.1-eksbuild.1
```

### アドレス割り当て

VPC は `10.40.0.0/20` とし、以下の `/22` 単位で管理します。作成するサブネットは初期 2 AZ 分だけです。

| CIDR | 用途 | 初期作成 |
| --- | --- | --- |
| `10.40.0.0/22` | `ap-northeast-1a` のプライベートサブネット | あり |
| `10.40.4.0/22` | `ap-northeast-1c` のプライベートサブネット | あり |
| `10.40.8.0/22` | 将来の 3 つ目の AZ 用 | なし |
| `10.40.12.0/22` | 将来の DB 用サブネット 1 つ分（配置 AZ は未定） | なし |

各 `/22` サブネットは、AWS が予約する 5 IP を除いて 1,019 IP を利用できます。未割り当ての範囲はアドレス計画上の確保であり、AWS リソースは作成しません。

第 3 AZ 用と DB 用の予約を含めると、VPC 内の `/22` 4 区画はすべて用途が決まっています。DB 用の範囲は EKS の `private_subnets` には含めず、DB 構築時に別のサブネットとして作成します。

将来ノードを 3 AZ に拡張する際は、クラスター接続用とノード配置用のサブネット指定を分離します。現在の組み込み `default` NodeClass はクラスターに指定したサブネットを使用します。第 3 AZ にノードを配置する際は、追加サブネットを選択するカスタム NodeClass と NodePool を作成します。EKS クラスターに指定するサブネットの AZ 集合は作成後に変更できないため、単に 3 つ目の AZ を追記するだけでは拡張できません。詳細は [EKS の VPC とサブネット要件](https://docs.aws.amazon.com/eks/latest/userguide/network-reqs.html) を参照してください。
