//! Minimal element tree over quick-xml: enough to navigate GPIF by tag.

use quick_xml::events::Event;
use quick_xml::Reader;

#[derive(Debug, Default)]
pub struct El {
    pub tag: String,
    pub attrs: Vec<(String, String)>,
    pub text: String,
    pub children: Vec<El>,
}

impl El {
    pub fn child(&self, tag: &str) -> Option<&El> { self.children.iter().find(|c| c.tag == tag) }
    pub fn children<'a>(&'a self, tag: &'a str) -> impl Iterator<Item = &'a El> + 'a {
        self.children.iter().filter(move |c| c.tag == tag)
    }
    pub fn attr(&self, name: &str) -> Option<&str> {
        self.attrs.iter().find(|(k, _)| k == name).map(|(_, v)| v.as_str())
    }
    pub fn text_of(&self, tag: &str) -> Option<&str> { self.child(tag).map(|c| c.text.trim()) }
    pub fn path(&self, tags: &[&str]) -> Option<&El> {
        tags.iter().try_fold(self, |e, t| e.child(t))
    }
}

fn element(e: &quick_xml::events::BytesStart) -> El {
    El {
        tag: String::from_utf8_lossy(e.name().as_ref()).into_owned(),
        attrs: e
            .attributes()
            .flatten()
            .map(|a| {
                let v = a.unescape_value().map(|v| v.into_owned()).unwrap_or_default();
                (String::from_utf8_lossy(a.key.as_ref()).into_owned(), v)
            })
            .collect(),
        ..El::default()
    }
}

pub fn parse(xml: &[u8]) -> Result<El, String> {
    let mut r = Reader::from_reader(xml);
    let mut stack: Vec<El> = vec![El::default()];
    let mut buf = Vec::new();
    loop {
        match r.read_event_into(&mut buf).map_err(|e| e.to_string())? {
            Event::Start(e) => stack.push(element(&e)),
            Event::Empty(e) => {
                let el = element(&e);
                stack.last_mut().unwrap().children.push(el);
            }
            Event::End(_) => {
                let el = stack.pop().ok_or("unbalanced XML")?;
                stack.last_mut().ok_or("unbalanced XML")?.children.push(el);
            }
            Event::Text(t) => {
                if let Some(top) = stack.last_mut() {
                    top.text.push_str(&t.unescape().map_err(|e| e.to_string())?);
                }
            }
            Event::CData(t) => {
                if let Some(top) = stack.last_mut() {
                    top.text.push_str(&String::from_utf8_lossy(&t));
                }
            }
            Event::Eof => break,
            _ => {}
        }
        buf.clear();
    }
    if stack.len() != 1 {
        return Err("unbalanced XML".into());
    }
    stack.pop().and_then(|mut root| root.children.pop()).ok_or_else(|| "empty document".into())
}
