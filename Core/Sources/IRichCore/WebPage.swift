import Foundation

enum WebPage {
    /// The whole page in one piece. Everything the user typed is placed with textContent, never as HTML.
    static let html = start + "<style>" + WebStyle.css + "</style>" + body + "<script>" + WebScript.base + WebScript.cards + WebScript.pages + WebScript.forms + "</script></body></html>"

    private static let start = #"""
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<title>iRich</title>
"""#

    private static let body = #"""
</head>
<body>
<form id="login" class="login">
  <div class="logo">iRich</div>
  <p data-t>Enter the code shown on your iPhone. Keep iRich open there.</p>
  <input id="code" inputmode="numeric" autocomplete="off" maxlength="6" aria-label="Code">
  <button class="primary" data-t>Open my records</button>
  <p id="loginError" class="error" role="alert"></p>
</form>
<div id="app" hidden>
  <aside>
    <div class="logo">iRich</div>
    <select id="ledger" aria-label="Ledger"></select>
    <nav id="nav"></nav>
    <button id="add" class="primary" data-t>Add record</button>
  </aside>
  <main>
    <header><h1 id="title"></h1><div id="tools"></div></header>
    <p id="error" class="error" role="alert"></p>
    <div id="view"></div>
  </main>
</div>
<dialog id="dialog"><form id="form"></form></dialog>
<datalist id="payees"></datalist>
<datalist id="tagNames"></datalist>
"""#
}
