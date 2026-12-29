//! App catalogue, installation and lifecycle: org.tvos.Apps1.
mod catalog;
mod install;
mod logos;
mod sandbox;
mod service;
mod state;
mod sway;
mod units;

#[tokio::main(flavor = "current_thread")]
async fn main() -> anyhow::Result<()> { service::serve().await }
