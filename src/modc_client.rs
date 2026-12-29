use crate::config::ModcConfig;
use anyhow::{bail, Context, Result};
use serde_json::{json, Value};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::RwLock;
use zeroize::Zeroizing;

/// Loopback client for My Own Data Center (MODC) omarchyd (/trpc/<procedure>).
/// Automatically refreshes expired access tokens via `user.refreshNativeAccess`.
#[derive(Clone)]
pub struct ModcClient {
    client: reqwest::Client,
    base_url: String,
    device_token: Arc<Zeroizing<String>>,
    access_token: Arc<RwLock<Zeroizing<String>>>,
}

impl ModcClient {
    pub fn new(cfg: &ModcConfig) -> Result<Self> {
        let client = reqwest::Client::builder()
            .timeout(Duration::from_secs(15))
            .build()
            .context("Failed to initialize HTTP client for MODC")?;
        Ok(Self {
            client,
            base_url: cfg.base_url.trim_end_matches('/').to_string(),
            device_token: Arc::new(Zeroizing::new(cfg.device_token.clone())),
            access_token: Arc::new(RwLock::new(Zeroizing::new(cfg.access_token.clone()))),
        })
    }

    pub async fn query(&self, procedure: &str, input: Option<Value>, public_proc: bool) -> Result<Value> {
        self.call(procedure, true, input, public_proc, false).await
    }

    pub async fn mutate(&self, procedure: &str, input: Value, public_proc: bool) -> Result<Value> {
        self.call(procedure, false, Some(input), public_proc, false).await
    }

    pub async fn ping(&self) -> Result<Value> {
        self.query("system.version", None, true).await
    }

    pub async fn refresh_access_token(&self) -> Result<()> {
        if self.device_token.is_empty() {
            bail!("MODC deviceToken not configured");
        }
        let payload = json!({ "deviceToken": self.device_token.as_str() });
        let data = Box::pin(self.call("user.refreshNativeAccess", false, Some(payload), true, true)).await?;
        let next = data
            .get("accessToken")
            .or_else(|| data.get("token"))
            .and_then(Value::as_str)
            .unwrap_or("");
        if next.is_empty() {
            bail!("MODC refresh did not return an accessToken");
        }
        let mut guard = self.access_token.write().await;
        *guard = Zeroizing::new(next.to_string());
        Ok(())
    }

    async fn call(
        &self,
        procedure: &str,
        is_query: bool,
        input: Option<Value>,
        public_proc: bool,
        retried: bool,
    ) -> Result<Value> {
        if !public_proc && self.access_token.read().await.is_empty() && !self.device_token.is_empty() {
            self.refresh_access_token().await?;
        }

        let mut url = format!("{}/trpc/{}", self.base_url, procedure);
        let mut req = if is_query {
            if let Some(ref val) = input {
                let encoded = url_encode(&serde_json::to_string(val)?);
                url.push_str("?input=");
                url.push_str(&encoded);
            }
            self.client.get(&url)
        } else {
            let empty = json!({});
            let body = input.as_ref().unwrap_or(&empty);
            self.client.post(&url).json(body)
        };

        req = req.header("Accept", "application/json");
        if !public_proc {
            let tok = self.access_token.read().await;
            if !tok.is_empty() {
                req = req.bearer_auth(tok.as_str());
            }
        }

        let resp = req
            .send()
            .await
            .with_context(|| format!("MODC request {} failed", procedure))?;
        let status = resp.status();

        if status.as_u16() == 401 && !public_proc && !retried && !self.device_token.is_empty() {
            self.refresh_access_token().await?;
            return Box::pin(self.call(procedure, is_query, input, public_proc, true)).await;
        }

        let body = resp.text().await.unwrap_or_default();
        let parsed: Value = serde_json::from_str(&body).unwrap_or(Value::Null);

        if !status.is_success() {
            let msg = parsed
                .pointer("/error/message")
                .and_then(Value::as_str)
                .map(str::to_string)
                .unwrap_or_else(|| format!("MODC HTTP {}", status));
            bail!("{}", msg);
        }

        if let Some(data) = parsed.pointer("/result/data") {
            return Ok(data.clone());
        }
        Ok(parsed)
    }
}

fn url_encode(s: &str) -> String {
    let mut out = String::new();
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{:02X}", b));
        }
    }
    out
}
