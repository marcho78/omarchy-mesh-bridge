pub mod modc;
pub mod omarchy;

use anyhow::Result;
use async_trait::async_trait;
use std::future::Future;
use std::pin::Pin;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CommandTier {
    Read,
    Write,
}

pub type ActionFuture = Pin<Box<dyn Future<Output = Result<String>> + Send>>;

pub struct ActionPlan {
    pub handler_name: &'static str,
    pub tier: CommandTier,
    pub summary: String,
    pub run: Box<dyn FnOnce() -> ActionFuture + Send>,
}

#[async_trait]
pub trait Handler: Send + Sync {
    fn name(&self) -> &'static str;
    fn resolve(&self, verb: &str, args: &[String]) -> Option<ActionPlan>;
}
