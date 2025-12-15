import{_ as i,c as a,o as n,aj as l}from"./chunks/framework.D-MsdiCN.js";const o=JSON.parse('{"title":"Comments and Literals","description":"","frontmatter":{},"headers":[],"relativePath":"basics/comments-literals.md","filePath":"basics/comments-literals.md"}'),t={name:"basics/comments-literals.md"};function h(e,s,p,k,r,d){return n(),a("div",null,[...s[0]||(s[0]=[l(`<h1 id="comments-and-literals" tabindex="-1">Comments and Literals <a class="header-anchor" href="#comments-and-literals" aria-label="Permalink to “Comments and Literals”">​</a></h1><h2 id="comments" tabindex="-1">Comments <a class="header-anchor" href="#comments" aria-label="Permalink to “Comments”">​</a></h2><p>HAPL supports 3 types of comments. Normal comments are ignored, but doc comments and top-level doc comments are used by the compiler to generate the package documentation.</p><div class="language-hapl"><button title="Copy Code" class="copy"></button><span class="lang">hapl</span><pre class="shiki shiki-themes github-light github-dark" style="--shiki-light:#24292e;--shiki-dark:#e1e4e8;--shiki-light-bg:#fff;--shiki-dark-bg:#24292e;" tabindex="0" dir="ltr"><code><span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;"># This is a oneline comment </span></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">### </span></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">This is a </span></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">multiline</span></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">comment</span></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">###</span></span>
<span class="line"></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">#d#</span></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">add(x: Int, y: Int)</span></span>
<span class="line"></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">This is a documentation comment which is going to be used in compiler doc generation!</span></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">Adds two numbers.</span></span>
<span class="line"></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">Parameters:</span></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">    x (Int): first number</span></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">    y (Int): second number</span></span>
<span class="line"></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">Returns:</span></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">    Int: the sum.</span></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;">#d#</span></span></code></pre></div><h2 id="literals" tabindex="-1">Literals <a class="header-anchor" href="#literals" aria-label="Permalink to “Literals”">​</a></h2><div class="language-hapl"><button title="Copy Code" class="copy"></button><span class="lang">hapl</span><pre class="shiki shiki-themes github-light github-dark" style="--shiki-light:#24292e;--shiki-dark:#e1e4e8;--shiki-light-bg:#fff;--shiki-dark-bg:#24292e;" tabindex="0" dir="ltr"><code><span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;"># String</span></span>
<span class="line"><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">abstraction</span><span style="--shiki-light:#24292E;--shiki-dark:#E1E4E8;"> my_str </span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">of</span><span style="--shiki-light:#005CC5;--shiki-dark:#79B8FF;"> String</span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;"> which</span><span style="--shiki-light:#032F62;--shiki-dark:#9ECBFF;"> &quot;This is a string!&quot;</span></span>
<span class="line"></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;"># Char</span></span>
<span class="line"><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">abstraction</span><span style="--shiki-light:#24292E;--shiki-dark:#E1E4E8;"> my_char </span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">of</span><span style="--shiki-light:#005CC5;--shiki-dark:#79B8FF;"> Char</span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;"> which</span><span style="--shiki-light:#032F62;--shiki-dark:#9ECBFF;"> &#39;A&#39;</span></span>
<span class="line"></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;"># Multiline String</span></span>
<span class="line"><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">abstraction</span><span style="--shiki-light:#24292E;--shiki-dark:#E1E4E8;"> multiline </span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">of</span><span style="--shiki-light:#005CC5;--shiki-dark:#79B8FF;"> String</span><span style="--shiki-light:#032F62;--shiki-dark:#9ECBFF;"> \`this is a</span></span>
<span class="line"><span style="--shiki-light:#032F62;--shiki-dark:#9ECBFF;">multiline</span></span>
<span class="line"><span style="--shiki-light:#032F62;--shiki-dark:#9ECBFF;">raw</span></span>
<span class="line"><span style="--shiki-light:#032F62;--shiki-dark:#9ECBFF;">string\`</span></span>
<span class="line"></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;"># Bool</span></span>
<span class="line"><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">abstraction</span><span style="--shiki-light:#24292E;--shiki-dark:#E1E4E8;"> is_true </span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">of</span><span style="--shiki-light:#005CC5;--shiki-dark:#79B8FF;"> Bool</span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;"> which</span><span style="--shiki-light:#005CC5;--shiki-dark:#79B8FF;"> true</span></span>
<span class="line"><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">abstraction</span><span style="--shiki-light:#24292E;--shiki-dark:#E1E4E8;"> is_false </span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">of</span><span style="--shiki-light:#005CC5;--shiki-dark:#79B8FF;"> Bool</span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;"> which</span><span style="--shiki-light:#005CC5;--shiki-dark:#79B8FF;"> false</span></span>
<span class="line"></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;"># Int</span></span>
<span class="line"><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">abstraction</span><span style="--shiki-light:#24292E;--shiki-dark:#E1E4E8;"> my_int </span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">of</span><span style="--shiki-light:#005CC5;--shiki-dark:#79B8FF;"> Int</span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;"> which</span><span style="--shiki-light:#005CC5;--shiki-dark:#79B8FF;"> 42</span></span>
<span class="line"></span>
<span class="line"><span style="--shiki-light:#6A737D;--shiki-dark:#6A737D;"># Float </span></span>
<span class="line"><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">abstraction</span><span style="--shiki-light:#24292E;--shiki-dark:#E1E4E8;"> my_float </span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;">of</span><span style="--shiki-light:#005CC5;--shiki-dark:#79B8FF;"> Float</span><span style="--shiki-light:#D73A49;--shiki-dark:#F97583;"> which</span><span style="--shiki-light:#005CC5;--shiki-dark:#79B8FF;"> 3.14</span></span></code></pre></div>`,6)])])}const g=i(t,[["render",h]]);export{o as __pageData,g as default};
