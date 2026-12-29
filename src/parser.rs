#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ParsedInput {
    Confirm { nonce: String, credential: String },
    Cancel { nonce: String },
    Command { totp: Option<String>, verb: String, args: Vec<String> },
}

pub fn parse_command_message(raw: &str) -> Option<ParsedInput> {
    let text = raw.trim();
    if text.is_empty() {
        return None;
    }
    let tokens: Vec<&str> = text.split_whitespace().collect();
    if tokens.is_empty() {
        return None;
    }

    let first_upper = tokens[0].to_ascii_uppercase();
    if (first_upper == "OK" || first_upper == "NO")
        && tokens.len() >= 2
        && tokens[1].len() == 4
        && tokens[1].bytes().all(|b| b.is_ascii_digit())
    {
        let nonce = tokens[1].to_string();
        if first_upper == "OK" {
            let credential = tokens.get(2).copied().unwrap_or("").to_string();
            return Some(ParsedInput::Confirm { nonce, credential });
        }
        return Some(ParsedInput::Cancel { nonce });
    }

    let (totp, idx) = if tokens.len() >= 2
        && tokens[0].len() == 6
        && tokens[0].bytes().all(|b| b.is_ascii_digit())
    {
        (Some(tokens[0].to_string()), 1)
    } else {
        (None, 0)
    };

    let verb = tokens[idx].trim_start_matches('/').to_ascii_lowercase();
    if verb.is_empty() {
        return None;
    }
    let args = tokens[idx + 1..].iter().map(|s| (*s).to_string()).collect();
    Some(ParsedInput::Command { totp, verb, args })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_totp_slash_and_confirm() {
        assert_eq!(
            parse_command_message("482910 /app restart jellyfin"),
            Some(ParsedInput::Command {
                totp: Some("482910".into()),
                verb: "app".into(),
                args: vec!["restart".into(), "jellyfin".into()],
            })
        );
        assert_eq!(
            parse_command_message("OK 7319 4321"),
            Some(ParsedInput::Confirm { nonce: "7319".into(), credential: "4321".into() })
        );
        assert_eq!(
            parse_command_message("no 7319"),
            Some(ParsedInput::Cancel { nonce: "7319".into() })
        );
    }
}
