use crate::config::RadioConfig;
use crate::radio::{MeshState, RadioAdapter};
use anyhow::{bail, Context, Result};
use async_trait::async_trait;
use serde_json::json;
use std::time::Duration;

const SEND_RETRY_BACKOFFS_MS: [u64; 3] = [700, 1500, 2500];

pub struct OffGridHttpAdapter {
    client: reqwest::Client,
    base_url: String,
    api_pin: String,
    retry_backoffs_ms: Vec<u64>,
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
            retry_backoffs_ms: SEND_RETRY_BACKOFFS_MS.to_vec(),
        })
    }

    #[cfg(test)]
    fn with_retry_backoffs(mut self, backoffs_ms: Vec<u64>) -> Self {
        self.retry_backoffs_ms = backoffs_ms;
        self
    }

    fn apply_auth(&self, req: reqwest::RequestBuilder) -> reqwest::RequestBuilder {
        if self.api_pin.is_empty() {
            req
        } else {
            req.header("X-Auth-Pin", &self.api_pin)
        }
    }

    fn is_retryable_send_status(status: reqwest::StatusCode, body: &str) -> bool {
        if status == reqwest::StatusCode::SERVICE_UNAVAILABLE || status == reqwest::StatusCode::TOO_MANY_REQUESTS {
            return true;
        }
        if status == reqwest::StatusCode::CONFLICT {
            // Listen-Only mode will not clear by retrying; transient LoRa busy / mid-ACK TX_FAILED will.
            return !body.contains("LISTEN_ONLY");
        }
        false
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

        let total_attempts = self.retry_backoffs_ms.len() + 1;
        for attempt in 0..total_attempts {
            match self.apply_auth(self.client.post(&url).json(&payload)).send().await {
                Ok(resp) => {
                    let status = resp.status();
                    if status.is_success() {
                        return Ok(());
                    }
                    let body = resp.text().await.unwrap_or_default();
                    if attempt < self.retry_backoffs_ms.len() && Self::is_retryable_send_status(status, &body) {
                        let delay_ms = self.retry_backoffs_ms[attempt];
                        eprintln!(
                            "[bridge] Radio TX busy (HTTP {} on attempt {}/{}), retrying in {}ms...",
                            status.as_u16(),
                            attempt + 1,
                            total_attempts,
                            delay_ms
                        );
                        tokio::time::sleep(Duration::from_millis(delay_ms)).await;
                        continue;
                    }
                    bail!("Off-Grid OS HTTP {} on /api/v1/mesh/send: {}", status, body);
                }
                Err(err) => {
                    if attempt < self.retry_backoffs_ms.len() {
                        let delay_ms = self.retry_backoffs_ms[attempt];
                        eprintln!(
                            "[bridge] Radio POST error (attempt {}/{}), retrying in {}ms: {}",
                            attempt + 1,
                            total_attempts,
                            delay_ms,
                            err
                        );
                        tokio::time::sleep(Duration::from_millis(delay_ms)).await;
                        continue;
                    }
                    return Err(err).with_context(|| format!("POST {} failed", url));
                }
            }
        }
        bail!("Exhausted retries sending DM via /api/v1/mesh/send")
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Arc;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::TcpListener;

    #[tokio::test]
    async fn retries_transient_409_tx_failed_and_succeeds() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let hits = Arc::new(AtomicUsize::new(0));
        let hits_srv = hits.clone();

        let srv = tokio::spawn(async move {
            for _ in 0..2 {
                let (mut sock, _) = listener.accept().await.unwrap();
                let mut buf = [0u8; 2048];
                let _ = sock.read(&mut buf).await;
                let n = hits_srv.fetch_add(1, Ordering::SeqCst);
                let resp = if n == 0 {
                    "HTTP/1.1 409 Conflict\r\nContent-Type: application/json\r\nContent-Length: 74\r\nConnection: close\r\n\r\n{\"error\":{\"code\":\"TX_FAILED\",\"message\":\"Could not transmit over LoRa\"}}"
                } else {
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{\"ok\":true}"
                };
                sock.write_all(resp.as_bytes()).await.unwrap();
            }
        });

        let mut cfg = RadioConfig::default();
        cfg.base_url = format!("http://{}", addr);
        let adapter = OffGridHttpAdapter::new(&cfg)
            .unwrap()
            .with_retry_backoffs(vec![20, 20]);

        adapter.send_direct_message(0x20edcf8f, "OK").await.unwrap();
        srv.await.unwrap();
        assert_eq!(hits.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn does_not_retry_listen_only_409() {
        assert!(OffGridHttpAdapter::is_retryable_send_status(
            reqwest::StatusCode::CONFLICT,
            r#"{"error":{"code":"TX_FAILED"}}"#
        ));
        assert!(!OffGridHttpAdapter::is_retryable_send_status(
            reqwest::StatusCode::CONFLICT,
            r#"{"error":{"code":"LISTEN_ONLY"}}"#
        ));
    }
}
