//! One model call as a unit of work: retries with jittered exponential backoff on retryable errors
//! (429, 5xx, timeouts, network, unparsable or truncated JSON), local validation of the reply, usage
//! accounting for every attempt (failed attempts cost money too), and immediate cancellation.

use std::sync::Mutex;
use std::time::Duration;

use rand::Rng;
use serde_json::Value;
use tokio::sync::watch;

use super::llm::{Llm, LlmError, LlmRequest, LlmResponse, Usage};

#[derive(Debug, Clone, PartialEq)]
pub enum CallError {
    Cancelled,
    Failed(String),
}

#[derive(Clone, Copy, Debug)]
pub struct RetryPolicy {
    /// Extra attempts after the first.
    pub retries: usize,
    pub base_ms: u64,
}

/// `base · 2^(attempt-1)`, times a random factor in `[0.5, 1.5)` so parallel units do not retry in step.
pub fn backoff(base_ms: u64, attempt: usize) -> Duration {
    let exp = base_ms.saturating_mul(1u64 << (attempt.saturating_sub(1)).min(6));
    let f: f64 = rand::rng().random_range(0.5..1.5);
    Duration::from_millis((exp as f64 * f) as u64)
}

pub async fn cancelled(rx: &mut watch::Receiver<bool>) {
    loop {
        if *rx.borrow() {
            return;
        }
        if rx.changed().await.is_err() {
            std::future::pending::<()>().await;
        }
    }
}

/// What a successful call returns: the parsed JSON, the finish reason and who answered.
#[derive(Clone, Debug)]
pub struct Reply {
    pub value: Value,
    pub provider: String,
    pub usage: Usage,
    pub elapsed_ms: u64,
}

/// Keep the full text of a reply that did not parse or validate in `req.debug_dir` (best effort), so a
/// broken reply can be studied after the retry has papered over it.
pub fn dump_rejected(req: &LlmRequest, resp: &LlmResponse, attempt: usize, reason: &str) {
    let Some(dir) = &req.debug_dir else { return };
    let ms = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis()).unwrap_or(0);
    let path = dir.join(format!("{}-{ms}-a{attempt}-{}.txt", req.tag, &uuid::Uuid::new_v4().simple().to_string()[..4]));
    let body = format!(
        "# reason: {reason}\n# model: {} provider: {} finish: {} attempt: {attempt} chars: {}\n\n{}",
        resp.model,
        resp.provider,
        resp.finish,
        resp.text.chars().count(),
        resp.text
    );
    if std::fs::create_dir_all(dir).and_then(|_| std::fs::write(&path, body)).is_ok() {
        tracing::warn!(tag = req.tag, "rejected reply saved to {}", path.display());
    }
}

/// Call until the reply parses and `validate` accepts it. `spent` gets the usage of every attempt.
pub async fn call_json(
    llm: &dyn Llm,
    req: LlmRequest,
    policy: RetryPolicy,
    spent: &Mutex<Usage>,
    mut cancel: watch::Receiver<bool>,
    validate: &(dyn Fn(&Value) -> Result<(), String> + Send + Sync),
) -> Result<Reply, CallError> {
    let mut last = String::new();
    for attempt in 0..=policy.retries {
        if *cancel.borrow() {
            return Err(CallError::Cancelled);
        }
        if attempt > 0 {
            tokio::select! {
                _ = tokio::time::sleep(backoff(policy.base_ms, attempt)) => {}
                _ = cancelled(&mut cancel) => return Err(CallError::Cancelled),
            }
        }
        let r = tokio::select! {
            r = llm.complete(req.clone()) => r,
            _ = cancelled(&mut cancel) => return Err(CallError::Cancelled),
        };
        let r: Result<Reply, LlmError> = match r {
            Ok(resp) => {
                spent.lock().unwrap().add(&resp.usage);
                tracing::info!(tag = req.tag, model = %req.model, provider = %resp.provider, ms = resp.elapsed_ms,
                    cost = resp.usage.cost_usd, inp = resp.usage.input_tokens, cached = resp.usage.cached_tokens,
                    out = resp.usage.output_tokens, think = resp.usage.reasoning_tokens, "study llm call");
                match resp.json() {
                    Err(e) => {
                        dump_rejected(&req, &resp, attempt, &e.message);
                        Err(e)
                    }
                    Ok(v) => match validate(&v) {
                        Ok(()) => Ok(Reply { value: v, provider: resp.provider.clone(), usage: resp.usage.clone(), elapsed_ms: resp.elapsed_ms }),
                        Err(m) => {
                            tracing::warn!(tag = req.tag, "reply rejected ({m}): {}", resp.text.chars().take(400).collect::<String>());
                            dump_rejected(&req, &resp, attempt, &m);
                            Err(LlmError { status: 0, message: m, retryable: true })
                        }
                    },
                }
            }
            Err(e) => Err(e),
        };
        match r {
            Ok(v) => return Ok(v),
            Err(e) => {
                tracing::warn!(tag = req.tag, attempt, "study llm call failed: {e}");
                last = e.to_string();
                if !e.retryable {
                    break;
                }
            }
        }
    }
    Err(CallError::Failed(last))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::study::llm::FakeLlm;

    #[test]
    fn backoff_grows_with_jitter() {
        for _ in 0..50 {
            let a = backoff(100, 1).as_millis();
            let b = backoff(100, 3).as_millis();
            assert!((50..150).contains(&a), "{a}");
            assert!((200..600).contains(&b), "{b}");
        }
    }

    #[tokio::test]
    async fn retries_bad_replies_then_gives_up_and_counts_every_attempt() {
        let fake = FakeLlm::new(|_, n| Ok(if n < 2 { "garbage".into() } else { "{\"ok\":true}".into() }));
        let spent = Mutex::new(Usage::default());
        let (_tx, rx) = watch::channel(false);
        let req = LlmRequest::new("extract", "m", None, "s", vec![], 10);
        let ok = call_json(&fake, req.clone(), RetryPolicy { retries: 2, base_ms: 1 }, &spent, rx.clone(), &|_| Ok(())).await.unwrap();
        assert_eq!(ok.value["ok"], true);
        assert_eq!(spent.lock().unwrap().cost_usd, 0.003);
        let r = call_json(&fake, req, RetryPolicy { retries: 1, base_ms: 1 }, &spent, rx, &|_| Err("nope".into())).await;
        assert!(matches!(r, Err(CallError::Failed(m)) if m.contains("nope")));
    }

    #[tokio::test]
    async fn rejected_replies_are_kept_in_full_in_the_debug_dir() {
        let long = format!("{{\"a\":\"{}\" oops", "x".repeat(900));
        let text = long.clone();
        let fake = FakeLlm::new(move |_, n| Ok(if n == 0 { text.clone() } else { "{\"ok\":true}".into() }));
        let dir = std::env::temp_dir().join(format!("beluga-dbg-{}", uuid::Uuid::new_v4().simple()));
        let mut req = LlmRequest::new("merge", "m", None, "s", vec![], 10);
        req.debug_dir = Some(dir.clone());
        let (_tx, rx) = watch::channel(false);
        let spent = Mutex::new(Usage::default());
        let r = call_json(&fake, req.clone(), RetryPolicy { retries: 1, base_ms: 1 }, &spent, rx.clone(), &|_| Ok(())).await.unwrap();
        assert_eq!(r.value["ok"], true);
        let files: Vec<_> = std::fs::read_dir(&dir).unwrap().flatten().collect();
        assert_eq!(files.len(), 1, "only the broken first attempt is kept");
        let body = std::fs::read_to_string(files[0].path()).unwrap();
        assert!(body.starts_with("# reason: reply is not JSON") && body.ends_with(&long), "the whole reply, not a prefix");
        // A reply that parses but fails validation is kept too; no `debug_dir`, no file.
        let ok = FakeLlm::new(|_, _| Ok("{\"ok\":true}".into()));
        let _ = call_json(&ok, req, RetryPolicy { retries: 0, base_ms: 1 }, &spent, rx.clone(), &|_| Err("nope".into())).await;
        assert_eq!(std::fs::read_dir(&dir).unwrap().count(), 2);
        let quiet = LlmRequest::new("merge", "m", None, "s", vec![], 10);
        let _ = call_json(&ok, quiet, RetryPolicy { retries: 0, base_ms: 1 }, &spent, rx, &|_| Err("nope".into())).await;
        assert_eq!(std::fs::read_dir(&dir).unwrap().count(), 2);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[tokio::test]
    async fn cancel_is_immediate() {
        let mut fake = FakeLlm::new(|_, _| Ok("{}".into()));
        fake.delay = Duration::from_secs(30);
        let (tx, rx) = watch::channel(false);
        let spent = Mutex::new(Usage::default());
        let t = std::time::Instant::now();
        let h = async {
            call_json(&fake, LlmRequest::new("x", "m", None, "s", vec![], 1), RetryPolicy { retries: 0, base_ms: 1 }, &spent, rx, &|_| Ok(()))
                .await
        };
        let (r, _) = tokio::join!(h, async {
            tokio::time::sleep(Duration::from_millis(20)).await;
            tx.send(true).unwrap();
        });
        assert_eq!(r.unwrap_err(), CallError::Cancelled);
        assert!(t.elapsed() < Duration::from_secs(1));
    }
}
