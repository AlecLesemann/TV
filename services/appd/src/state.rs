//! What appd remembers between runs.
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
pub struct State {
    /// Web apps added by the user, and preinstalled ones they removed.
    pub installed: BTreeSet<String>,
    pub removed: BTreeSet<String>,
    /// Profile to app to Unix time.
    pub opened: BTreeMap<String, BTreeMap<String, u64>>,
}
