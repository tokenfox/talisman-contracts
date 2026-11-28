// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title TalismanEngineInspectorScript
/// @notice The script behind the inspector that {TalismanEngineV1}'s HTML
///         viewer can carry, stored as an SSTORE2 blob.
/// @dev Runs after {TalismanEngineViewerScript} and talks to the viewer only
///      through `window.TalismanEngine`, so a page can also load it on its
///      own. Key I shows or hides two lines in the viewer's left corners: the
///      backend, the mesh's faces, those drawn and the Canvas2D pieces at the
///      top; the keys, with the culling and the light, at the bottom. While
///      they show, B switches between WebGL and Canvas2D, C turns the style's
///      culling on or off, and L switches between per-vertex and flat lighting.
///      Keys pressed with Ctrl, Cmd or Alt, or into a text field, are left
///      alone. A press on the page takes the keyboard focus: the viewer's drag
///      cancels the press, which would otherwise keep the keys with the page
///      around a frame holding the viewer.
library TalismanEngineInspectorScript {
    string internal constant JS = "(function(){var T=window.TalismanEngine;if(!T||!T.onDraw)return;"
        "function bar(at){var d=document.createElement('div');d.style.cssText='position:fixed;'+at+':8px;left:8px;z-index:9;"
        "padding:3px 6px;border-radius:3px;background:rgba(0,0,0,0.6);color:#e8e8e8;"
        "font:10px/1.4 ui-monospace,Menlo,Consolas,monospace;white-space:pre;pointer-events:none;display:none';"
        "document.body.appendChild(d);return d;}var p=bar('top'),q=bar('bottom');"
        "function show(s){if(p.style.display==='none')return;"
        "p.textContent=(s.backend==='2d'?'Canvas2D':'WebGL')+(s.forced?' forced':'')+'  '+s.faces+' faces  '+s.drawn+' drawn'"
        "+(s.backend==='2d'?'  '+s.pieces+' pieces':'');"
        "q.textContent='[B]ackend  [C]ull '+s.cull+'  [L]ight '+(s.flat?'flat':'per-vertex')+'  [I] close';}"
        "T.onDraw(show);" "window.addEventListener('pointerdown',function(){window.focus();},true);"
        "window.addEventListener('keydown',function(e){if(e.ctrlKey||e.metaKey||e.altKey)return;"
        "var t=e.target;if(t&&(t.tagName==='INPUT'||t.tagName==='TEXTAREA'||t.isContentEditable))return;"
        "var k=(e.key||'').toLowerCase(),open=p.style.display!=='none',s=T.state();"
        "if(k==='i'){p.style.display=q.style.display=open?'none':'block';show(s);}"
        "else if(open&&k==='b')T.set({backend:s.backend==='2d'?'webgl':'2d'});"
        "else if(open&&k==='c')T.set({cull:s.cull==='none'});" "else if(open&&k==='l')T.set({flat:!s.flat});"
        "else return;e.preventDefault();});})();";
}
