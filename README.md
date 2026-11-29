# EKS Auto Mode + Managed Argo CD の検証環境

Terraform で、NAT を使わないプライベートサブネット上の EKS Auto Mode と CloudWatch Observability を構築します。その後、EKS Argo CD Capability、IAM Identity Center、GitHub CodeConnections、Private ECR を組み合わせ、小さな Web アプリを GitOps でデプロイします。

これは公開用のサンプルです。実アカウントの認証情報、state、plan、接続元 IP、生成済みマニフェストは含みません。既存の環境をこのサンプルで上書きせず、新規検証環境用として値を設定してください。

## 構成

| 対象 | 設定 |
| --- | --- |
| VPC | 例: `10.40.0.0/20`、2 AZ に `/22` のプライベートサブネット |
| 予約範囲 | 第3 AZ 用 `/22` と DB 用 `/22`。サブネットは未作成 |
| ノード | EKS Auto Mode、組み込み `general-purpose` NodePool |
| Kubernetes API | private は常時有効。任意で管理者 IPv4 `/32` に限定した public を有効化 |
| AWS API 接続 | EC2、ECR API/DKR、EKS、EKS Auth、Logs、Monitoring の interface endpoint と S3 gateway endpoint |
| 監視 | CloudWatch Observability を個別リソースで管理。OTel Container Insights、Fluent Bit、Pod Identity、ログ保持7日 |
| Argo CD | AWS 管理の Capability。公開 UI/API に Identity Center 認証 |
| Git 認証 | CodeConnections。PAT や GitHub App の秘密鍵は Terraform に渡さない |
| 検証アプリ | Private ECR のイメージを digest 固定、ClusterIP、手元では port-forward |

[アドオン管理・収集設定・アドレス設計の詳細](docs/architecture.md)を参照してください。初期構成には ALB、NLB、NAT Gateway、中継 EC2 はありません。アプリがなくても監視用 Pod がノードを必要とします。EKS、Auto Mode、EC2/EBS、VPC endpoint、CloudWatch、Argo CD Capability、ECR 等は課金対象です。[EKS 料金](https://aws.amazon.com/eks/pricing/)

## ディレクトリ

- ルート: VPC、EKS、IAM、CloudWatch。基盤用の独立した state
- `platform/`: Identity Center グループ、Argo CD、CodeConnections、ECR。platform 用の独立した state
- `gitops/`: 別の GitOps リポジトリにコピーする検証アプリとイメージソース
- `scripts/`: 一時プレビューと公開前の検査
- `tests/`: AWS リソースを作成しない Terraform mock test

## 1. 認証・ツール・state の準備

AWS CLI v2、kubectl、Python 3、Terraform、Git を用意します。イメージのビルドには Docker が必要です。macOS で tfenv を使う場合:

```sh
brew install tfenv gitleaks
tfenv install
terraform version
```

`.terraform-version` と lock file は検証時のバージョンを固定しています。実行時に AWS が対応する Kubernetes／アドオンのバージョンを確認してください。対応確認コマンドは[構成の詳細](docs/architecture.md)にあります。

AWS CLI の `eks-dev` プロファイルを、対象アカウントの作業用 IAM ロールで認証済みにします。サンプルのロール名は `PlatformEksAdmin` です。root のアクセスキーは使いません。IAM Identity Center による AWS アカウントアクセスを使う環境では、既存の permission set への割り当てと `aws configure sso`／`aws sso login` を利用できます。このリポジトリは CLI 認証用ユーザーやロールを作成しません。

```sh
export AWS_PROFILE=eks-dev
aws sts get-caller-identity
```

Terraform 用ロールには VPC／EC2／EKS／IAM／CloudWatch／CodeConnections／ECR 等の作成・更新権限と `iam:PassRole` が必要です。クラスター管理用の `admin_role_arn` には、STS の assumed-role ARN ではなく、既存 IAM ロールの ARN を指定します。

state 用 S3 バケットを事前に作成し、バージョニング、暗号化、パブリックアクセスブロックを有効にします。この Terraform は state バケットを作成・削除しません。S3 lock file を使うため、実行ロールに state と lock file への適切な S3 権限を付与してください。

```sh
cp backend.hcl.example backend.hcl
cp terraform.tfvars.example terraform.tfvars
```

`backend.hcl` のバケット名・リージョン・state キー、および `terraform.tfvars` のアカウント ID・管理者ロール・AZ 等を実値に変更します。これらは Git 管理外です。例の `123456789012` はダミーです。

手元から kubectl を使う場合は、接続元を確認して `public_access_cidrs` に IPv4 `/32` を設定します。`[]` のままなら CloudShell VPC 等から接続します。

```sh
curl -fsS https://checkip.amazonaws.com
```

```hcl
# ドキュメント用の IP。実際の接続元 IPv4 に置き換えること。
public_access_cidrs = ["203.0.113.10/32"]
```

## 2. 基盤の適用

```sh
terraform init -backend-config=backend.hcl
terraform fmt -check -recursive
terraform validate
terraform test
terraform plan -out=foundation.tfplan
terraform apply foundation.tfplan
terraform output
```

plan を読んでから適用します。接続元 IP が変わった場合も `terraform.tfvars` を更新し、新しい plan を作って適用します。public と private の併用では VPC 内の通信は private 側を使用します。[EKS エンドポイント設定](https://docs.aws.amazon.com/eks/latest/userguide/cluster-endpoint.html)

手元の接続元を許可した場合:

```sh
aws --profile eks-dev eks update-kubeconfig \
  --region ap-northeast-1 --name agent-platform-dev --alias agent-platform-dev
AWS_PROFILE=eks-dev kubectl --context agent-platform-dev get nodes
```

private のみの場合は、管理ロールで AWS コンソールに入り、CloudShell の VPC 環境を作成します。ルートの `terraform output` から `vpc_id`、`private_subnet_ids_by_az` の1つ、`cloudshell_security_group_id` を指定します。CloudShell 内で `aws eks update-kubeconfig` を実行してください。通常の CloudShell では private API に到達できません。

## 3. Argo CD と GitOps

[platform の導入手順](platform/README.md)に従い、Identity Center の準備、platform の適用、GitHub の接続認可、イメージの登録、初回 Application の登録を行います。検証アプリは Argo CD に同期させます。

[GitOps サンプルの使い方](gitops/README.md)では、別リポジトリにコピーする範囲と ECR イメージ更新の手順を説明します。

## 4. 手元のブラウザで確認

public API を自分の IPv4 `/32` に許可し、CLI を管理ロールで認証した状態で実行します。

```sh
python3 scripts/preview_gitops_demo.py \
  --account-id 123456789012 --profile eks-dev \
  --role-name PlatformEksAdmin --region ap-northeast-1 --cluster agent-platform-dev
```

アカウント ID は実値に置き換えてください。ブラウザで `http://127.0.0.1:18080/` を開き、`GitOps deployment succeeded` を確認します。スクリプトは一時 kubeconfig を使用し、CA 検証と IAM 認証を有効にしたまま `kubectl port-forward` を実行します。待ち受けは localhost のみです。`Ctrl+C` で終了し、Pod が置き換わって接続が切れたら再実行します。

## Headlamp でクラスターを確認

[Headlamp デスクトップの導入手順](docs/headlamp-desktop.md)に従うと、PC の kubeconfig と既存 IAM ロールで EKS の Pod を確認できます。クラスターへの追加デプロイや Headlamp 用の port-forward は不要です。

## 5. 公開時の扱い

初回にローカル hook を有効化します。

```sh
git config core.hooksPath .githooks
git add .
python3 scripts/check_public_files.py
gitleaks git --pre-commit --staged --redact --no-banner .
```

検査は**ステージ済みの内容**を対象にします。実アカウント ID、公開 IP、AWS リソース ID、秘密鍵・トークン形式、state／plan／ローカル設定の混入を検出します。Gitleaks と組み合わせても、すべての機密情報を検出できる保証はありません。公開対象の差分も確認してください。

既存履歴がある場合は、push 前に履歴全体も検査します。

```sh
gitleaks git --redact --no-banner --log-opts="--all" .
git diff --cached --stat
```

- `.terraform.lock.hcl`、`*.example`、テンプレートは公開対象です。
- `terraform.tfvars`、`backend.hcl`、state／plan、ログ、kubeconfig、`.env`、秘密鍵、`*.local.*` は公開しません。
- `sensitive = true` は表示を抑える機能であり、state や plan から秘密情報を消すものではありません。
- Git に記録済みの値は `.gitignore` や最新ファイルの変更だけでは履歴から消えません。認証情報が露出した場合は失効・再発行を先に行い、履歴も対処します。
- 既存の非公開運用リポジトリをそのまま公開へ切り替えず、公開対象と全履歴を確認します。自分の環境のスクリーンショットや apply 出力もコミットしないでください。

[Terraform backend と機密情報](https://developer.hashicorp.com/terraform/language/backend)、[Gitleaks](https://github.com/gitleaks/gitleaks)も参照してください。

## 制約と後続検証

この構成は検証用です。Argo CD の discovery 用に Secret を含む全リソースの読み取り権限を付与しています。複数環境・本番では Identity Center の集約、権限の分離、監視範囲、監査ログ、ネットワーク境界、復旧手順を設計してください。

今後の検証対象は `ClusterResourceOptimizationPolicy` による Pod リソース最適化です。まず推奨モードで観測し、負荷や HPA への影響を確認してから自動適用を検討します。[AWS の説明](https://docs.aws.amazon.com/eks/latest/userguide/auto-resource-optimization.html)

## 削除

[検証終了時の詳しい削除手順](docs/teardown.md)に、アプリ・platform・基盤の削除順、state の退避、残存リソースと S3 旧バージョンの確認をまとめています。

アプリを停止・削除する場合は、先に Git／Argo CD 側で扱います。Capability の削除ポリシーは `RETAIN` なので、Capability を削除してもアプリは自動削除されません。ECR はイメージが残ると削除に失敗します。削除対象を確認し、platform、基盤の順に destroy の plan を作成して適用してください。基盤の削除はロググループと保存ログも削除します。state バケットと Identity Center インスタンス・個人ユーザーはこの Terraform の管理対象外です。
