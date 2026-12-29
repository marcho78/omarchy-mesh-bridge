use crate::config::RadioConfig;
use crate::radio::{MeshState, RadioAdapter};
use anyhow::{bail, Context, Result};
use async_trait::async_trait;
use serde_json::json;
use std::time::Duration;

pub struct OffGridHttpAdapter {
    client: reqwest::Client,
    base_url: String,
    api_pin: String,
}

impl OffGridHttpAdapter {
    pub fn new(cfg: &RadioConfig) -> Result<Self> {
        let client = reqwest::Client::builder()
            .timeout(Duration::from_secs(8))
            .build()
            .context("Failed to initialize HTTP client for Off-Grid OS radio")?;
        Ok(Self {
            client,
            base_url: cfg.base_url.trim_end_matches('/').to_string(),
            api_pin: cfg.api_pin.clone(),
        })
    }

    fn apply_auth(&self, req: reqwest::RequestBuilder) -> reqwest::RequestBuilder {
        if self.api_pin.is_empty() {
            req
        } else {
            req.header("X-Auth-Pin", &self.api_pin)
        }
    }
}

#[async_trait]
impl RadioAdapter for OffGridHttpAdapter {
    async fn fetch_state(&self) -> Result<MeshState> {
        let url = format!("{}/api/v1/mesh/state", self.base_url);
        let resp = self
            .apply_auth(self.client.get(&url))
            .send()
            .await
            .with_context(|| format!("GET {} failed", url))?;
        let status = resp.status();
        let body = resp.text().await.unwrap_or_default();
        if !status.is_success() {
            bail!("Off-Grid OS HTTP {} on /api/v1/mesh/state: {}", status, body);
        }
        serde_json::from_str::<MeshState>(&body).context("Invalid JSON from /api/v1/mesh/state")
    }

    async fn send_direct_message(&self, peer_node_id: u32, text: &str) -> Result<()> {
        let url = format!("{}/api/v1/mesh/send", self.base_url);
        let payload = json!({
            "isChannel": false,
            "peerNodeId": peer_node_id,
            "text": text,
        });
        let resp = self
            .apply_auth(self.client.post(&url).json(&payload))
            .send()
            .await
            .with_context(|| format!("POST {} failed", url))?;
        let status = resp.status();
        if !status.is_success() {
            let body = resp.text().await.unwrap_or_default();
            bail!("Off-Grid OS HTTP {} on /api/v1/mesh/send: {}", status, body);
        }
        Ok(())
    }
}
