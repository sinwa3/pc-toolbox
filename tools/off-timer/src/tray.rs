//! 트레이 아이콘: 클릭하면 열기, 우클릭하면 메뉴(열기 / 종료), 마우스를 올리면 남은 시간.

use std::sync::Arc;
use std::sync::mpsc::{Receiver, Sender, channel};

use eframe::egui;
use tray_icon::menu::{Menu, MenuEvent, MenuItem};
use tray_icon::{Icon, MouseButton, MouseButtonState, TrayIcon, TrayIconBuilder, TrayIconEvent};

use crate::win;

/// 트레이나 두 번째 실행에서 온 요청.
#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Cmd {
    Open,
    Quit,
}

/// 요청을 앱으로 보내고 화면을 깨운다. 창이 숨어 있어도 `App::logic`이 곧바로 돈다.
#[derive(Clone)]
pub struct Sink {
    tx: Sender<Cmd>,
    ctx: egui::Context,
}

impl Sink {
    pub fn send(&self, cmd: Cmd) {
        let _ = self.tx.send(cmd);
        self.ctx.request_repaint();
    }
}

pub fn cmd_channel(ctx: &egui::Context) -> (Sink, Receiver<Cmd>) {
    let (tx, rx) = channel();
    (Sink { tx, ctx: ctx.clone() }, rx)
}

pub struct Tray {
    icon: TrayIcon,
    tip: String,
}

impl Tray {
    /// 만들지 못하면 None. 그때는 창을 숨기지 않고 예전처럼 닫기 전에 묻는다.
    pub fn new(sink: Sink) -> Option<Self> {
        let menu = Menu::new();
        menu.append(&MenuItem::with_id("open", "열기", true, None)).ok()?;
        menu.append(&MenuItem::with_id("quit", "종료", true, None)).ok()?;

        let icon = TrayIconBuilder::new()
            .with_menu(Box::new(menu))
            .with_menu_on_left_click(false)
            .with_icon(load_icon()?)
            .build()
            .ok()?;

        let s = sink.clone();
        TrayIconEvent::set_event_handler(Some(move |e| {
            if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. } = e {
                s.send(Cmd::Open);
            }
        }));
        MenuEvent::set_event_handler(Some(Arc::new(move |e: MenuEvent| match e.id.0.as_str() {
            "open" => sink.send(Cmd::Open),
            "quit" => sink.send(Cmd::Quit),
            _ => {}
        })));
        Some(Self { icon, tip: String::new() })
    }

    /// 마우스를 올렸을 때 보이는 글. 바뀌었을 때만 Windows에 알린다.
    pub fn set_tip(&mut self, tip: String) {
        // 실패하면(탐색기가 다시 켜지는 중 등) 다음 번에 다시 시도한다.
        if tip != self.tip && self.icon.set_tooltip(Some(&tip)).is_ok() {
            self.tip = tip;
        }
    }

    /// 트레이 아이콘에서 Windows 알림을 띄운다.
    pub fn notify(&self, title: &str, text: &str) {
        win::tray_balloon(self.icon.window_handle(), title, text);
    }
}

/// exe에 들어 있는 아이콘(1번)을 트레이 크기로 읽고, 안 되면 창 아이콘을 쓴다.
fn load_icon() -> Option<Icon> {
    let s = win::small_icon_size();
    Icon::from_resource(1, Some((s, s)))
        .or_else(|_| Icon::from_rgba(include_bytes!("../assets/icon-64.rgba").to_vec(), 64, 64))
        .ok()
}
