# Managed Argo CD と GitOps の準備

基盤の EKS が ACTIVE になってから、このディレクトリを独立した state として適用します。サンプルは同一アカウント・同一リージョンの Identity Center を1つ参照します。既存の組織用 Identity Center がある場合はその運用に合わせ、アカウントごとに別インスタンスを増やす構成を前提にしないでください。

## 1. Identity Center

未導入の検証アカウントでは、IAM Identity Center コンソールで対象リージョンにアカウントインスタンスを作成します。個人ユーザーとパスワードはコンソールで管理します。この Terraform はインスタンス・個人ユーザー・グループ所属を管理しません。

```sh
export AWS_PROFILE=eks-dev
aws sts get-caller-identity
aws sso-admin list-instances --region ap-northeast-1
```

インスタンスの ARN と Identity Store ID が1つずつ取得できることを確認します。アカウントインスタンスは、このサンプルの Argo CD サインイン用です。CLI による AWS アカウントアクセスの認証設定とは別です。

## 2. Terraform

```sh
cd platform  # 基盤ディレクトリから
cp backend.hcl.example backend.hcl
cp terraform.tfvars.example terraform.tfvars
```

バケット名・アカウント ID・クラスター名と `gitops_repository` を変更します。`gitops_repository` は `owner/repository` 形式です。ルートと同じ S3 バケットを使えますが、**state キーは必ず分けます**。

```sh
terraform init -backend-config=backend.hcl
terraform validate
terraform plan -out=platform.tfplan
terraform apply platform.tfplan
terraform output -raw argocd_url
```

作成対象は Argo CD Capability、専用ロール、`argocd-admins` グループ、CodeConnections、ECR と関連権限です。IAM trust には `capabilities.eks.amazonaws.com` に対する `sts:AssumeRole` と `sts:TagSession` を含めます。IAM 反映待ちで Capability 作成が失敗した場合は、信頼ポリシーを確認した上で新しい plan を作成して再適用します。

Identity Center コンソールで自分のユーザーを Terraform 作成済みの `argocd-admins` に追加し、出力 URL から Argo CD にサインインします。UI/API は公開 URL、認証は Identity Center、Argo CD の ADMIN 割り当てはグループ単位です。

`AmazonEKSAdminViewPolicy` はクラスター全体の Secret を含む読み取り権限を与えます。アプリ書き込みは `gitops-demo` namespace の `AmazonEKSEditPolicy` と、後述の AppProject によって制限します。EKS が自動作成する Capability 基本アクセス権も別途存在します。本番へ展開する前に必要な権限を再評価してください。

## 3. GitHub 接続とイメージ

CodeConnections は作成直後 `PENDING` です。AWS コンソールの CodeConnections で、Terraform が作成した接続を選び、保留中の接続を更新します。`AWS Connector for GitHub` のインストール対象は **Only select repositories** で対象の GitOps リポジトリだけを指定し、AWS 側で接続を完了して `AVAILABLE` を確認します。

```sh
terraform output gitops_connection_arn
terraform output -raw gitops_repository_url
terraform output -raw gitops_demo_ecr_url
```

[GitOps サンプル](../gitops/README.md)に従ってアプリ・イメージを準備し、GitOps リポジトリに push します。CodeConnections の URL は Terraform 出力で生成します。PAT、GitHub App 秘密鍵、認証トークンを Kubernetes Secret や Terraform に保存する必要はありません。Argo CD の Repositories 一覧が空でも、この直接連携で同期できます。[AWS のリポジトリ設定](https://docs.aws.amazon.com/eks/latest/userguide/argocd-configure-repositories.html)

## 4. 初回だけ Application を登録

platform ディレクトリで初期マニフェストを生成します。**このファイルには実環境の識別子が入るため Git 管理外**です。

```sh
terraform output -raw gitops_bootstrap_yaml > bootstrap.local.yaml
```

Kubernetes API に到達できる管理用端末で実行します。以下はクラスター名をサンプルのまま使う例です。

```sh
aws --profile eks-dev eks update-kubeconfig \
  --region ap-northeast-1 --name agent-platform-dev --alias agent-platform-dev
AWS_PROFILE=eks-dev kubectl --context agent-platform-dev --request-timeout=15s get --raw=/version
AWS_PROFILE=eks-dev kubectl --context agent-platform-dev apply -f bootstrap.local.yaml
AWS_PROFILE=eks-dev kubectl --context agent-platform-dev -n argocd \
  wait --for=jsonpath='{.status.health.status}'=Healthy application/gitops-demo-dev --timeout=300s
AWS_PROFILE=eks-dev kubectl --context agent-platform-dev -n argocd get application gitops-demo-dev
AWS_PROFILE=eks-dev kubectl --context agent-platform-dev -n gitops-demo get pods,svc
```

private API のみの場合は CloudShell VPC を使います。CloudShell VPC はファイルアップロードができないため、生成した YAML を確認して CloudShell のエディター等に貼り付け、ファイルとして保存します。CloudShell では管理用ロールのコンソールセッションを使い、上記コマンドのローカル用 `--profile eks-dev`／`AWS_PROFILE=eks-dev` を除いて実行します。

この初回 apply は AppProject・クラスター登録・Application の3つです。アプリの Deployment／Service／ConfigMap は Git を読んだ Argo CD が作成します。登録 Secret にはクラスター ARN とプロジェクト名だけを含み、認証情報は含みません。AppProject の `sourceNamespaces: [argocd]` は Managed Argo CD で必要です。

タイムアウトした場合は Application の条件を確認します。

```sh
AWS_PROFILE=eks-dev kubectl --context agent-platform-dev -n argocd \
  get application gitops-demo-dev -o yaml
```

`Synced / Healthy`、Pod の Ready を確認したら、ルート README のプレビュー手順で HTTP 応答を確認します。その後のアプリ更新は Git の commit／push で反映されます。bootstrap リソース自体はこの Application の同期対象外です。
