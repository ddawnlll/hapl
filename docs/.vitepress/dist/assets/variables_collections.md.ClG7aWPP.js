import{_ as a,c as n,o as e,aj as t}from"./chunks/framework.D-MsdiCN.js";const g=JSON.parse('{"title":"Collections","description":"","frontmatter":{},"headers":[],"relativePath":"variables/collections.md","filePath":"variables/collections.md"}'),i={name:"variables/collections.md"};function p(l,s,c,o,r,d){return e(),n("div",null,[...s[0]||(s[0]=[t(`<h1 id="collections" tabindex="-1">Collections <a class="header-anchor" href="#collections" aria-label="Permalink to “Collections”">​</a></h1><h3 id="arrays" tabindex="-1">Arrays <a class="header-anchor" href="#arrays" aria-label="Permalink to “Arrays”">​</a></h3><p>Arrays are stacked values which have the same type.</p><h2 id="syntax" tabindex="-1">Syntax: <a class="header-anchor" href="#syntax" aria-label="Permalink to “Syntax:”">​</a></h2><div class="language-"><button title="Copy Code" class="copy"></button><span class="lang"></span><pre class="shiki shiki-themes github-light github-dark" style="--shiki-light:#24292e;--shiki-dark:#e1e4e8;--shiki-light-bg:#fff;--shiki-dark-bg:#24292e;" tabindex="0" dir="ltr"><code><span class="line"><span>abstraction name of [Type : size] which value</span></span></code></pre></div><h2 id="examples" tabindex="-1">Examples: <a class="header-anchor" href="#examples" aria-label="Permalink to “Examples:”">​</a></h2><div class="language-"><button title="Copy Code" class="copy"></button><span class="lang"></span><pre class="shiki shiki-themes github-light github-dark" style="--shiki-light:#24292e;--shiki-dark:#e1e4e8;--shiki-light-bg:#fff;--shiki-dark-bg:#24292e;" tabindex="0" dir="ltr"><code><span class="line"><span># Simple fixed-size array</span></span>
<span class="line"><span>abstraction arr of [Int : 4] which [1, 2, 3, 4]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># 2D array (matrix) - 2 rows of 3 floats each</span></span>
<span class="line"><span>abstraction matrix of [[Float : 3] : 2] which [[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># Array of abstracted types</span></span>
<span class="line"><span>abstraction readings of [Temperature : 3] which [20.0, 21.5, 23.0]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># Nested array with size constraints at each level</span></span>
<span class="line"><span>abstraction sensors of [[Temperature : 4] : 3] which [</span></span>
<span class="line"><span>  [20.0, 21.0, 22.0, 23.0],</span></span>
<span class="line"><span>  [19.5, 20.5, 21.5, 22.5],</span></span>
<span class="line"><span>  [21.0, 22.0, 23.0, 24.0]</span></span>
<span class="line"><span>]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># Usage</span></span>
<span class="line"><span>arr-&gt;len, (arr |&gt;&gt; String) |&gt; printf &lt;| &quot;Our array: %s has length of %i&quot;</span></span></code></pre></div><p>Key Properties:</p><p>Size is part of the type contract (: size) Memory layout is contiguous and predetermined Semantic correctness: guarantees exactly N elements</p><h3 id="lists" tabindex="-1">Lists <a class="header-anchor" href="#lists" aria-label="Permalink to “Lists”">​</a></h3><p>Lists are basically dynamically-sized collections of the same type.</p><p>Syntax:</p><div class="language-"><button title="Copy Code" class="copy"></button><span class="lang"></span><pre class="shiki shiki-themes github-light github-dark" style="--shiki-light:#24292e;--shiki-dark:#e1e4e8;--shiki-light-bg:#fff;--shiki-dark-bg:#24292e;" tabindex="0" dir="ltr"><code><span class="line"><span>abstraction name of [Type] which value</span></span></code></pre></div><p>Examples:</p><div class="language-"><button title="Copy Code" class="copy"></button><span class="lang"></span><pre class="shiki shiki-themes github-light github-dark" style="--shiki-light:#24292e;--shiki-dark:#e1e4e8;--shiki-light-bg:#fff;--shiki-dark-bg:#24292e;" tabindex="0" dir="ltr"><code><span class="line"><span># Simple dynamic list</span></span>
<span class="line"><span>abstraction list of [Int] which [1, 2, 3, 4]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># Can grow or shrink at runtime</span></span>
<span class="line"><span>abstraction numbers of [Int] which [1, 2, 3, 4, 5, 6]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># Nested dynamic lists (ragged arrays possible)</span></span>
<span class="line"><span>abstraction grid of [[Temperature]] which [</span></span>
<span class="line"><span>  [20.0, 21.5],</span></span>
<span class="line"><span>  [22.0, 23.5, 24.0]  # Different lengths allowed</span></span>
<span class="line"><span>]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># Map-like structures with dynamic collections</span></span>
<span class="line"><span>abstraction config of {String : [Int]} which {</span></span>
<span class="line"><span>  &quot;ports&quot;: [80, 443, 8080],</span></span>
<span class="line"><span>  &quot;timeouts&quot;: [30, 60]</span></span>
<span class="line"><span>}</span></span>
<span class="line"><span></span></span>
<span class="line"><span># Usage</span></span>
<span class="line"><span>list-&gt;len, (list |&gt;&gt; String) |&gt; printf &lt;| &quot;Our list: %s has length of %i&quot;</span></span></code></pre></div><h3 id="vectors" tabindex="-1">Vectors <a class="header-anchor" href="#vectors" aria-label="Permalink to “Vectors”">​</a></h3><p>Vectors are mathematical abstractions representing direction and magnitude in N-dimensional space. Sounds complex right? Don&#39;t worry it&#39;s not so different from Vectors, just with extra math.</p><p>Syntax:</p><div class="language-"><button title="Copy Code" class="copy"></button><span class="lang"></span><pre class="shiki shiki-themes github-light github-dark" style="--shiki-light:#24292e;--shiki-dark:#e1e4e8;--shiki-light-bg:#fff;--shiki-dark-bg:#24292e;" tabindex="0" dir="ltr"><code><span class="line"><span>abstraction name of Vector[Type : dimensions] which value</span></span>
<span class="line"><span></span></span>
<span class="line"><span># or for dynamic dimension vectors:</span></span>
<span class="line"><span></span></span>
<span class="line"><span>abstraction name of Vector[Type] which value</span></span></code></pre></div><p>Examples:</p><div class="language-"><button title="Copy Code" class="copy"></button><span class="lang"></span><pre class="shiki shiki-themes github-light github-dark" style="--shiki-light:#24292e;--shiki-dark:#e1e4e8;--shiki-light-bg:#fff;--shiki-dark-bg:#24292e;" tabindex="0" dir="ltr"><code><span class="line"><span># 3D vector (fixed dimensions)</span></span>
<span class="line"><span>abstraction velocity of Vector[Float : 3] which [1.5, 2.0, -0.5]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># 2D position vector</span></span>
<span class="line"><span>abstraction position of Vector[Int : 2] which [10, 20]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># 4D spacetime vector</span></span>
<span class="line"><span>abstraction spacetime of Vector[Float : 4] which [100.0, 10.0, 20.0, 30.0]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># Dynamic-dimension vector (e.g., feature vector in ML)</span></span>
<span class="line"><span>abstraction features of Vector[Float] which [0.1, 0.5, 0.3, 0.9, 0.2]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># Vector of abstracted types</span></span>
<span class="line"><span>abstraction forces of Vector[Force : 3] which [10.0, -5.0, 3.5]</span></span>
<span class="line"><span></span></span>
<span class="line"><span># Usage with vector operations</span></span>
<span class="line"><span>velocity-&gt;magnitude |&gt; printf &lt;| &quot;Speed: %f units/s&quot;</span></span>
<span class="line"><span>position + velocity |&gt; move_object</span></span></code></pre></div><p>Key Properties:</p><ul><li>Supports mathematical operations (dot product, cross product, magnitude, normalization)</li><li>Dimensions typically fixed for geometric/physics vectors</li><li>Semantic meaning: represents direction + magnitude, not just a collection</li><li>Type enforces mathematical correctness (e.g., can&#39;t add 2D and 3D vectors)</li></ul><table tabindex="0"><thead><tr><th>Feature</th><th>Array</th><th>List</th><th>Vector (Math)</th><th>Rust Equivalent</th><th>C++ Equivalent</th></tr></thead><tbody><tr><td>Size</td><td>Fixed (<code>: n</code>)</td><td>Dynamic</td><td>Usually fixed (<code>: n</code>)</td><td><code>[T; N]</code>, <code>Vec&lt;T&gt;</code> (list)</td><td><code>std::array&lt;T, N&gt;</code>, <code>std::vector&lt;T&gt;</code> (list)</td></tr><tr><td>Syntax</td><td><code>[Type : size]</code></td><td><code>[Type]</code></td><td><code>Vector[Type : dim]</code></td><td><code>[T; N]</code>, <code>Vec&lt;T&gt;</code></td><td><code>std::array&lt;T, N&gt;</code>, <code>std::vector&lt;T&gt;</code></td></tr><tr><td>Semantic</td><td>Contiguous storage</td><td>Growable collection</td><td>Mathematical entity</td><td>Arrays: contiguous, Vec: growable</td><td>Contiguous storage for both array &amp; vector</td></tr><tr><td>Operations</td><td>Index, slice</td><td>Append, remove, index</td><td>Dot, cross, norm</td><td><code>Index</code>, <code>push</code>, <code>pop</code></td><td><code>[]</code>, <code>push_back</code>, <code>pop_back</code></td></tr><tr><td>Nesting</td><td>Rectangular grids</td><td>Ragged allowed</td><td>Typically flat</td><td><code>[[T; N]; M]</code>, <code>Vec&lt;Vec&lt;T&gt;&gt;</code></td><td><code>std::array&lt;std::array&lt;T&gt;&gt;</code>, <code>std::vector&lt;std::vector&lt;T&gt;&gt;</code></td></tr><tr><td>Use Case</td><td>Fixed buffers, matrices</td><td>Dynamic data, sequences</td><td>Physics, graphics, ML</td><td><code>glam::Vec3</code>, <code>nalgebra</code> vectors</td><td><code>glm::vec3</code>, <code>Eigen::Vector3f</code></td></tr></tbody></table>`,24)])])}const u=a(i,[["render",p]]);export{g as __pageData,u as default};
