pub mod offgrid_http;

use anyhow::Result;
use async_trait::async_trait;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct MeshMessage {
    #[serde(default)]
    pub seq_id: u64,
    #[serde(default)]
    pub protocol: u8,
    #[serde(default)]
    pub is_channel: bool,
    #[serde(default)]
    pub channel_id: u8,
    #[serde(default)]
    pub peer_node_id: u32,
    #[serde(default)]
    pub outgoing: bool,
    #[serde(default)]
    pub pki: bool,
    #[serde(default)]
    pub ts: u64,
    #[serde(default)]
    pub rssi: f32,
    #[serde(default)]
    pub snr: f32,
    #[serde(default)]
    pub hops: u8,
    #[serde(default)]
    pub sender: String,
    #[serde(default)]
    pub text: String,
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct MeshState {
    #[serde(default)]
    pub active_protocol: u8,
    #[serde(default)]
    pub revision: u64,
    #[serde(default)]
    pub peers: Vec<serde_json::Value>,
    #[serde(default)]
    pub messages: Vec<MeshMessage>,
}

#[async_trait]
pub trait RadioAdapter: Send + Sync {
    async fn fetch_state(&self) -> Result<MeshState>;
    async fn send_direct_message(&self, peer_node_id: u32, text: &str) -> Result<()>;
}
