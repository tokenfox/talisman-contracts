// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Base64} from "solady/utils/Base64.sol";
import {LibString} from "solady/utils/LibString.sol";
import {IShackled} from "../../src/shackled/IShackled.sol";
import {ShackledTalisman} from "../../src/shackled/ShackledTalisman.sol";
import {ShackledTalismanWebsite} from "../../src/shackled/ShackledTalismanWebsite.sol";
import {MockShackled} from "../mocks/MockShackled.sol";
import {deployEngine} from "../ShackledTalisman.t.sol";

contract ShackledTalismanWebsiteTest is Test {
    MockShackled internal mock;
    ShackledTalisman internal st;
    ShackledTalismanWebsite internal site;

    function setUp() public {
        mock = new MockShackled();
        st = new ShackledTalisman(IShackled(address(mock)), deployEngine());
        site = new ShackledTalismanWebsite(st);
    }

    function test_resolvesThroughRequest() public view {
        assertEq(site.resolveMode(), bytes32("5219"));
        assertEq(address(site.shackled()), address(mock));
    }

    function test_index_linksEveryPieceAndLoadsImagesNearTheViewport() public view {
        (uint256 status, string memory body, ShackledTalismanWebsite.KeyValue[] memory headers) = _get(_path());
        assertEq(status, 200);
        _assertContentType(headers, "text/html; charset=utf-8");
        assertTrue(LibString.startsWith(body, "<!DOCTYPE html>"));
        assertTrue(LibString.contains(body, '<a href="/0"><noscript><img loading="lazy" src="/0/image.svg" alt="">'));
        assertTrue(LibString.contains(body, '<a href="/1023"><noscript><img loading="lazy" src="/1023/image.svg"'));
        assertEq(LibString.split(body, "<noscript><img ").length - 1, 1024);
        assertEq(LibString.split(body, "<img ").length - 1, 1024);
        assertTrue(LibString.contains(body, "i.src=a.getAttribute('href')+'/image.svg'"));
        assertTrue(LibString.contains(body, '<form action="/" onsubmit='));
        assertTrue(LibString.contains(body, "new IntersectionObserver("));
        assertTrue(LibString.contains(body, "<kbd>&larr; &uarr; &rarr; &darr;</kbd>move<kbd>Enter</kbd>open"));
        assertTrue(LibString.contains(body, "if(h==='search'){q.focus()}"));
        assertTrue(LibString.contains(body, "if(k==='Escape'){document.activeElement.blur();scrollTo(0,0);"));
        assertTrue(LibString.contains(body, "else if(c+d<0){search()}"));
    }

    function test_piece_showsViewerTraitsAndAssetLinks() public view {
        (uint256 status, string memory body, ShackledTalismanWebsite.KeyValue[] memory headers) = _get(_path("1"));
        assertEq(status, 200);
        _assertContentType(headers, "text/html; charset=utf-8");
        assertTrue(LibString.contains(body, "<h1>Shackled Genesis #1</h1>"));
        assertTrue(
            LibString.contains(body, '<div class="art"><noscript><img src="/1/image.svg" alt="Shackled Genesis #1">')
        );
        assertTrue(LibString.contains(body, "f.src='/1/viewer.html';"));
        assertTrue(LibString.contains(body, '<p class="drag">Drag to rotate.</p>'));
        assertTrue(LibString.contains(body, "<dt>Structure</dt><dd>Extruded</dd>"));
        assertTrue(LibString.contains(body, "<dt>Chroma</dt><dd>Vivid Ink</dd>"));
        assertTrue(LibString.contains(body, "<dt>Prisms</dt><dd>1</dd>"));
        assertTrue(
            LibString.contains(body, '<a class="btn" href="/1/image.svg" target="_blank" rel="noopener">Image</a>')
        );
        assertTrue(
            LibString.contains(
                body, '<a class="btn" href="/1/metadata.json" target="_blank" rel="noopener">Metadata</a>'
            )
        );
        assertTrue(
            LibString.contains(
                body, '<a class="btn" href="/0">&larr; Previous</a><a class="btn" href="/2">Next &rarr;</a>'
            )
        );
        assertTrue(LibString.contains(body, '<a class="btn" href="/#1">Home</a>'));
        assertTrue(LibString.contains(body, "<kbd>&larr; &rarr;</kbd>previous / next<kbd>Esc</kbd>home"));
        assertTrue(LibString.contains(body, "var go={ArrowLeft:'/0',ArrowRight:'/2',Escape:'/#1',"));
    }

    function test_assets_areShackledTalismanOutputs() public view {
        _assertAsset("image.svg", st.tokenSVG(1), "image/svg+xml");
        _assertAsset("viewer.html", st.tokenHTML(1), "text/html; charset=utf-8");
        _assertAsset("metadata.json", st.tokenJSON(1), "application/json");
    }

    function test_search_answersWithThePiece() public view {
        (, string memory piece,) = _get(_path("1"));
        (uint256 status, string memory body,) = site.request(_path(), _query("t", "1"));
        assertEq(status, 200);
        assertEq(body, piece);
        (status, body,) = site.request(_path(""), _query("t", "1"));
        assertEq(status, 200);
        assertEq(body, piece);

        (status,,) = site.request(_path(), _query("t", "2"));
        assertEq(status, 404);
        (status,,) = site.request(_path(), _query("t", "x"));
        assertEq(status, 404);
        (status,,) = site.request(_path(), _query("t", ""));
        assertEq(status, 404);

        (, string memory index,) = _get(_path());
        (status, body,) = site.request(_path(), _query("ref", "1"));
        assertEq(status, 200);
        assertEq(body, index);
    }

    function test_unknownPaths_are404() public view {
        _assert404(_path("2"));
        _assert404(_path("01"));
        _assert404(_path("1024"));
        _assert404(_path("10000"));
        _assert404(_path("+1"));
        _assert404(_path("x"));
        _assert404(_path("", ""));
        _assert404(_path("favicon.ico"));
        _assert404(_path("1", "image.png"));
        _assert404(_path("2", "image.svg"));
        _assert404(_path("1", "", ""));
        _assert404(_path("1", "image.svg", "x"));
    }

    function test_trailingSlashIsIgnored() public view {
        (uint256 status, string memory body,) = _get(_path(""));
        assertEq(status, 200);
        (, string memory index,) = _get(_path());
        assertEq(body, index);

        (status, body,) = _get(_path("1", ""));
        assertEq(status, 200);
        (, string memory piece,) = _get(_path("1"));
        assertEq(body, piece);

        (status, body,) = _get(_path("1", "image.svg", ""));
        assertEq(status, 200);
        assertEq(body, st.tokenSVG(1));
    }

    function test_dataURL_framesTheWebsiteOnW3eth() public view {
        bytes memory url = site.dataURL();
        string memory prefix = "data:text/html;base64,";
        assertTrue(LibString.startsWith(string(url), prefix));
        string memory html = string(Base64.decode(LibString.slice(string(url), bytes(prefix).length)));
        assertTrue(LibString.startsWith(html, "<!DOCTYPE html>"));
        assertTrue(
            LibString.contains(
                html, string.concat("var o='https://", LibString.toHexString(address(site)), ".w3eth.io',")
            )
        );
        assertTrue(LibString.contains(html, "f.src=o+l.pathname+l.search+l.hash;"));
        assertTrue(LibString.contains(html, "if(e.source!==f.contentWindow||e.origin!==o"));
        assertTrue(LibString.contains(html, "f.setAttribute('allow','clipboard-write');"));
        assertTrue(
            LibString.contains(
                html,
                string.concat(
                    '<noscript><iframe title="Shackled Genesis" src="https://',
                    LibString.toHexString(address(site)),
                    '.w3eth.io/"></iframe></noscript>'
                )
            )
        );
        _assertAscii(html);
    }

    function test_pagesTellAFrameWhereTheyAre() public view {
        (, string memory index,) = _get(_path());
        (, string memory piece,) = _get(_path("1"));
        string memory post = "parent.postMessage({path:location.pathname+location.hash,title:document.title},'*')";
        assertTrue(LibString.contains(index, post));
        assertTrue(
            LibString.endsWith(index, '<div id="toast" role="status"></div><script>sync()</script></body></html>')
        );
        assertTrue(LibString.contains(piece, post));
        assertTrue(
            LibString.endsWith(piece, '<div id="toast" role="status"></div><script>sync()</script></body></html>')
        );
        assertTrue(LibString.contains(index, "history.replaceState(null,'','/');sync();"));
    }

    function test_credit_onThePieceInTheFooterElsewhere() public view {
        string memory copySt = string.concat(
            "<span>",
            LibString.toHexStringChecksummed(address(st)),
            '</span><button class="copy" data-copy="',
            LibString.toHexStringChecksummed(address(st)),
            '"'
        );
        string memory copyShackled = string.concat('data-copy="', LibString.toHexStringChecksummed(address(mock)), '"');

        (, string memory piece,) = _get(_path("1"));
        assertFalse(LibString.contains(piece, "<footer>"));
        assertTrue(LibString.contains(piece, '<div class="credit"><p>Rendered by ShackledTalisman</p>'));
        assertTrue(LibString.contains(piece, copySt));
        assertTrue(LibString.contains(piece, copyShackled));
        assertLt(LibString.indexOf(piece, '<div class="credit">'), LibString.indexOf(piece, "</aside>"));

        (, string memory index,) = _get(_path());
        assertTrue(LibString.contains(index, '<footer><div class="credit">'));
        assertTrue(LibString.contains(index, copySt));
        (, string memory missing,) = _get(_path("2"));
        assertTrue(LibString.contains(missing, '<footer><div class="credit">'));
    }

    function test_pagesAreAscii() public view {
        (, string memory index,) = _get(_path());
        _assertAscii(index);
        (, string memory piece,) = _get(_path("1"));
        _assertAscii(piece);
        (, string memory missing,) = _get(_path("2"));
        _assertAscii(missing);
    }

    // --- helpers -------------------------------------------------------------

    function _query(string memory key, string memory value)
        internal
        pure
        returns (ShackledTalismanWebsite.KeyValue[] memory q)
    {
        q = new ShackledTalismanWebsite.KeyValue[](1);
        q[0] = ShackledTalismanWebsite.KeyValue(key, value);
    }

    function _get(string[] memory resource)
        internal
        view
        returns (uint256, string memory, ShackledTalismanWebsite.KeyValue[] memory)
    {
        return site.request(resource, new ShackledTalismanWebsite.KeyValue[](0));
    }

    function _assertAsset(string memory name, string memory expected, string memory contentType) internal view {
        (uint256 status, string memory body, ShackledTalismanWebsite.KeyValue[] memory headers) = _get(_path("1", name));
        assertEq(status, 200);
        assertEq(body, expected);
        _assertContentType(headers, contentType);
    }

    function _assert404(string[] memory resource) internal view {
        (uint256 status, string memory body, ShackledTalismanWebsite.KeyValue[] memory headers) = _get(resource);
        assertEq(status, 404);
        assertTrue(LibString.contains(body, "<h1>Not found</h1>"));
        _assertContentType(headers, "text/html; charset=utf-8");
    }

    function _assertContentType(ShackledTalismanWebsite.KeyValue[] memory headers, string memory value) internal pure {
        assertEq(headers.length, 1);
        assertEq(headers[0].key, "Content-Type");
        assertEq(headers[0].value, value);
    }

    function _assertAscii(string memory s) internal pure {
        bytes memory b = bytes(s);
        for (uint256 i; i < b.length; ++i) {
            assertLt(uint8(b[i]), 0x80);
        }
    }

    function _path() internal pure returns (string[] memory r) {
        r = new string[](0);
    }

    function _path(string memory a) internal pure returns (string[] memory r) {
        r = new string[](1);
        r[0] = a;
    }

    function _path(string memory a, string memory b) internal pure returns (string[] memory r) {
        r = new string[](2);
        (r[0], r[1]) = (a, b);
    }

    function _path(string memory a, string memory b, string memory c) internal pure returns (string[] memory r) {
        r = new string[](3);
        (r[0], r[1], r[2]) = (a, b, c);
    }
}

/// @dev Serves real pieces from the live Shackled contract and the deployed
///      ShackledTalisman. Skipped without MAINNET_RPC_URL. Read-only: the fork
///      is local.
contract ShackledTalismanWebsiteForkTest is Test {
    address constant SHACKLED_TALISMAN = 0xB2A0B9907ad00d5C40207c55116c366fB0512747;
    uint256 constant DEPLOY_BLOCK = 26_514_973;

    ShackledTalismanWebsite internal site;

    function setUp() public {
        string memory rpc = vm.envOr("MAINNET_RPC_URL", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
        }
        vm.createSelectFork(rpc, DEPLOY_BLOCK + 1);
        site = new ShackledTalismanWebsite(ShackledTalisman(SHACKLED_TALISMAN));
    }

    function test_fork_servesFirstAndLastPiece() public view {
        string[] memory r = new string[](1);
        r[0] = "0";
        (uint256 status, string memory body,) = site.request(r, new ShackledTalismanWebsite.KeyValue[](0));
        assertEq(status, 200);
        assertTrue(LibString.contains(body, "<h1>Shackled Genesis #0</h1>"));
        r[0] = "1023";
        (status,,) = site.request(r, new ShackledTalismanWebsite.KeyValue[](0));
        assertEq(status, 200);
    }
}
