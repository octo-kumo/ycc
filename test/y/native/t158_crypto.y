// std/crypto against known answers: the RFC and FIPS vectors, and
// RSA/ECDSA signatures made by Python's cryptography (good and tampered).
import crypto;
import struct;
def u(s: str) -> [byte] { struct.unhex(s) };
def output(result: Result<[byte], crypto.Error>) -> [byte] {
    if let { value: v } = result { return v; };
    exit(1);
    []
};
def tampered(result: Result<[byte], crypto.Error>) -> bool {
    if let { error: e } = result { e.code == crypto.AUTH_FAILED } else { false }
};
def aes(raw: [byte], block: [byte]) -> [byte] {
    if let { value: key } = crypto.aes_key(raw) {
        return output(crypto.aes_encrypt(key, block));
    };
    exit(1);
    []
};
def show(what: str, b: [byte]) { println(what, " ", struct.hex(b)); };
show("sha256(0)", crypto.sha256(bytes("")));
show("sha384(0)", crypto.sha384(bytes("")));
show("sha512(0)", crypto.sha512(bytes("")));
show("sha256(3)", crypto.sha256(bytes("abc")));
show("sha384(3)", crypto.sha384(bytes("abc")));
show("sha512(3)", crypto.sha512(bytes("abc")));
show("sha256(56)", crypto.sha256(bytes("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")));
show("sha384(56)", crypto.sha384(bytes("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")));
show("sha512(56)", crypto.sha512(bytes("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")));
show("hmac", crypto.hmac(crypto.hash_sha256(), bytes("key"), bytes("The quick brown fox jumps over the lazy dog")));
let prk = crypto.hkdf_extract(crypto.hash_sha256(), u("000102030405060708090a0b0c"), u("0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b"));
show("hkdf_prk", prk);
show("hkdf_okm", crypto.hkdf_expand(crypto.hash_sha256(), prk, u("f0f1f2f3f4f5f6f7f8f9"), 42));
show("poly1305", output(crypto.poly1305(u("85d6be7857556d337f4452fe42d506a80103808afb0db2fd4abff6af4149f51b"), bytes("Cryptographic Forum Research Group"))));
show("chacha_seal", output(crypto.chacha_seal(u("aff1fe38efd51a0f6b90c5f254c2a276a30a10d31d018e480c0e14dc9aa7b6d0"), u("88460834a1d40e78a83c1663"), u("508bcbbe1de9e12915d4f1b0"), u("23f397f2c68ee01ab359854d53558dafe4f54f3c4140b1dce14d83f5b4ac28a2aecd5b6bbd0c74293054838d329a146f710fc64a25d0103151cb20d62343b64eea869d676fc3c9ecf58f080f19d70ec5"))));
show("chacha_open", output(crypto.chacha_open(u("aff1fe38efd51a0f6b90c5f254c2a276a30a10d31d018e480c0e14dc9aa7b6d0"), u("88460834a1d40e78a83c1663"), u("508bcbbe1de9e12915d4f1b0"), u("9254f381a439c613fb0efef3ccc4ee8b5f10aa0d6e6d0b8f16f41691c09d02dfda9db5971485d531a03cac49abdf55c22cd697b7fecfbd36e416d5c6688c3c5201c60e30afe37e96112ea1c0149c5d45721f3269fca9b3c951abc435c32358cf"))));
println("chacha_tampered ", tampered(crypto.chacha_open(u("aff1fe38efd51a0f6b90c5f254c2a276a30a10d31d018e480c0e14dc9aa7b6d0"), u("88460834a1d40e78a83c1663"), u("508bcbbe1de9e12915d4f1b0"), u("9254f381a438c613fb0efef3ccc4ee8b5f10aa0d6e6d0b8f16f41691c09d02dfda9db5971485d531a03cac49abdf55c22cd697b7fecfbd36e416d5c6688c3c5201c60e30afe37e96112ea1c0149c5d45721f3269fca9b3c951abc435c32358cf"))));
show("aes128", aes(u("000102030405060708090a0b0c0d0e0f"), u("00112233445566778899aabbccddeeff")));
show("aes256", aes(u("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"), u("00112233445566778899aabbccddeeff")));
show("gcm128_seal", output(crypto.gcm_seal(u("15e3db6cf395c3025e3d1c4b2cbb77fd"), u("73329c9e62626c327ad7a008"), u("415fe11131a33b"), u("5decba59cc58c88af346d1186b5a0cf17f0aeebfcb228f10d1a86968b7b2aa9f032fb96edf10f3bb6a"))));
show("gcm128_open", output(crypto.gcm_open(u("15e3db6cf395c3025e3d1c4b2cbb77fd"), u("73329c9e62626c327ad7a008"), u("415fe11131a33b"), u("124844ce8a65378235ca0d3f5ecc7e66e3c70643c08118489d959dba1da27f45915db70d1dfeabf3fbf465159cf57a5c6af008faf56ece192a"))));
println("gcm128_tampered ", tampered(crypto.gcm_open(u("15e3db6cf395c3025e3d1c4b2cbb77fd"), u("73329c9e62626c327ad7a008"), u("415fe11131a33b"), u("124844ce8a65378235ca0d3f5ecc7e66e3c70643c08118489d959dba1da27f45915db70d1dfeabf3fbf465159cf57a5c6af008faf56ece192b"))));
show("gcm256_seal", output(crypto.gcm_seal(u("e3f25323c33865e7d4e0d78d89295bf8a4830617152537c92e09a09548ebdc8e"), u("f614b86ad85a3cda5f1601ca"), u("d09aa2dde7d1a0"), u("0ef6f5cf9060d4673452c399ad8cfd0e3101465f17c6650491ff0b9024f0ad3d15b2508cce49520766"))));
show("gcm256_open", output(crypto.gcm_open(u("e3f25323c33865e7d4e0d78d89295bf8a4830617152537c92e09a09548ebdc8e"), u("f614b86ad85a3cda5f1601ca"), u("d09aa2dde7d1a0"), u("ad76eba1b1a5a8f2a6309ffabde27f7976da925382f2b34c96f889db906cc4d2c58b3b6777f23546e2845dbd2c5372bfa666e847838c0893f3"))));
println("gcm256_tampered ", tampered(crypto.gcm_open(u("e3f25323c33865e7d4e0d78d89295bf8a4830617152537c92e09a09548ebdc8e"), u("f614b86ad85a3cda5f1601ca"), u("d09aa2dde7d1a0"), u("ad76eba1b1a5a8f2a6309ffabde27f7976da925382f2b34c96f889db906cc4d2c58b3b6777f23546e2845dbd2c5372bfa666e847838c0893f2"))));
show("x25519", output(crypto.x25519(u("a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4"), u("e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c"))));
show("x25519_base", output(crypto.x25519_base(u("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"))));
let rn = u("ad9f65997f40e1f8a1cc90e8ce3e8e6e05fd102baa4fcd1807c35d537d7f6e05d9695999560b691f080b813c54a80dc1b89f2b400688f437190acbc2c576dfbb44dc801617b6bc68a748f2d2ac23f970f2d8ebac99be8254392d17ff9d32ba6759321525c3c92031c59ba9f69917cb4a9bc905fe6666188ab3d8f021c75d2cb7c55195bf33812d49d6edf19418cf976cb2e20313093e380d6495f1a2d37400a630598649bbac91e85c1d15b83bd495509aeca04840b0b99295cbedc6e2f0a0dad2c04dbc63aa66ed3de8fafab7ae98393f370b350958fa6b8236ac2f711ff7acb5852bf1d25c3b4de52cbe30737c299affb1a73c3457cd6cf7a5ff92f5b98073");
println("rsa_pkcs1 ", crypto.rsa_verify_pkcs1(rn, u("010001"), u("30c5ad8d8555702a58cd9b4b417c286172d1ee5b986e5a999fa1b2cd4219f4e4"), u("29c46cf4c9e7028afbb09176224770a5e9b300c0def82cfef173f8be0ac6c7604adb50cd8133146d58953cf43d1a20d1b0b1a1750472668aae0805d0e9f86742cbfe9bf2fc48f61893143f8eac1593492a8dc7684bf258f8272086847dbe97080229a63b6365da78e2b8a4ac431e29222c41f74c81a4c6a481054ab104dcd16f121746bbc6bb73103f8a59a2aaac83056b6b0d475dd699116abdec97f773d346953c45fe33f8b4cb39c0f409f7908e416739c2668a07ebe5722c9bc46fbe817d64097933e40d9e2fe60321c5319b289d184643111ffcc0b0d90787184659c0059b0054a517d1beddad3464a17b8edf4399405b3fccec61946fd1aee5822b94f1")));
println("rsa_pkcs1_other ", crypto.rsa_verify_pkcs1(rn, u("010001"), u("5da6e605f83d6e50aeef28b476772c881a530fef8e0de8e044a09957cc0fd66f"), u("29c46cf4c9e7028afbb09176224770a5e9b300c0def82cfef173f8be0ac6c7604adb50cd8133146d58953cf43d1a20d1b0b1a1750472668aae0805d0e9f86742cbfe9bf2fc48f61893143f8eac1593492a8dc7684bf258f8272086847dbe97080229a63b6365da78e2b8a4ac431e29222c41f74c81a4c6a481054ab104dcd16f121746bbc6bb73103f8a59a2aaac83056b6b0d475dd699116abdec97f773d346953c45fe33f8b4cb39c0f409f7908e416739c2668a07ebe5722c9bc46fbe817d64097933e40d9e2fe60321c5319b289d184643111ffcc0b0d90787184659c0059b0054a517d1beddad3464a17b8edf4399405b3fccec61946fd1aee5822b94f1")));
println("rsa_pss ", crypto.rsa_verify_pss(rn, u("010001"), crypto.hash_sha256(), u("30c5ad8d8555702a58cd9b4b417c286172d1ee5b986e5a999fa1b2cd4219f4e4"), u("a4d48f0a6db7882984bb550fe9213c6283906e33f6186aa77d9ab08228aebe944fce871531e2fddcd371184a3d30d0212da295295ace87b1fc0c9ecb2bc80288190e30a54440d92319a8f32eb08dbbbe19fff28001fe009d370b16dc151aa8e81d5055e8795810cff4d6131c3f4e87867b6170b8d095c112d0c108c2cc640355a0dc48cd2e82f3712e9e54cd0e87b3aed8db6c3dcc4667eda19f97cf3c5ca0cf2013eac973554ccbb3162b187412ff08df5ca65ad07d542f45a0acfffe21de821ec1b55d5ee39e31b8b1ec43fbe932a1e1b41cc0c7b975177eef837953d5ba35b063f6dee18919fb451244916386c8bd866188dcf34446add34fc2ea0523262e")));
println("rsa_pss_tampered ", crypto.rsa_verify_pss(rn, u("010001"), crypto.hash_sha256(), u("30c5ad8d8555702a58cd9b4b417c286172d1ee5b986e5a999fa1b2cd4219f4e4"), u("a5d48f0a6db7882984bb550fe9213c6283906e33f6186aa77d9ab08228aebe944fce871531e2fddcd371184a3d30d0212da295295ace87b1fc0c9ecb2bc80288190e30a54440d92319a8f32eb08dbbbe19fff28001fe009d370b16dc151aa8e81d5055e8795810cff4d6131c3f4e87867b6170b8d095c112d0c108c2cc640355a0dc48cd2e82f3712e9e54cd0e87b3aed8db6c3dcc4667eda19f97cf3c5ca0cf2013eac973554ccbb3162b187412ff08df5ca65ad07d542f45a0acfffe21de821ec1b55d5ee39e31b8b1ec43fbe932a1e1b41cc0c7b975177eef837953d5ba35b063f6dee18919fb451244916386c8bd866188dcf34446add34fc2ea0523262e")));
println("ecdsa_p256 ", crypto.ecdsa_verify(crypto.p256(), u("f95be70bb2652594826b065da603ed43b7aaf8809b176f1e796b62f2dca6b8a7"), u("cc3aa19d5e0642382dadb57586bba75ab59084a9e3c58348bd8b522d7f89f033"), u("30c5ad8d8555702a58cd9b4b417c286172d1ee5b986e5a999fa1b2cd4219f4e4"), u("1e59903b4d59f29cc6be6bcfe69d46ba7432a7d8228939bb06ed130b81de208d"), u("5335faa7756a2685e4e3f4698dfd2067f745cb61028dabffd9ee41a697c967b0")));
println("ecdsa_p256_other ", crypto.ecdsa_verify(crypto.p256(), u("f95be70bb2652594826b065da603ed43b7aaf8809b176f1e796b62f2dca6b8a7"), u("cc3aa19d5e0642382dadb57586bba75ab59084a9e3c58348bd8b522d7f89f033"), u("30c5ad8d8555702a58cd9b4b417c286172d1ee5b986e5a999fa1b2cd4219f4e4"), u("5335faa7756a2685e4e3f4698dfd2067f745cb61028dabffd9ee41a697c967b0"), u("1e59903b4d59f29cc6be6bcfe69d46ba7432a7d8228939bb06ed130b81de208d")));
println("ecdsa_p384 ", crypto.ecdsa_verify(crypto.p384(), u("ea913fdfb6a31ffa73dda5235bf1f95ef5679c56c3d55b5cea679d9a78cf3947c494f439e8768266364e12c5a484a990"), u("881c2af974a88a4b0b7cf36e3dfb0defb8bc6fb95995caea8822166b3548746d77cb1b193517b28e3daa98fc6084b485"), u("87dcd8bb0d6e6e812440e1703c14c9928b5ba7b748399f647fee1f62f16c958d288c9a842afaf7da63484e33312ab297"), u("e7fd1c7d8f77f421e0e8900f14df2a13863e9286026511d81e493825e0296f91c854fbdc827903ac313322aaba8e895e"), u("c9d91e956639622006da2d959522cc1a84b2ef1d04ff42c07f8796ba68ef5685e2e5c9513eb609cf43767426db6b30dc")));
println("ecdsa_p384_other ", crypto.ecdsa_verify(crypto.p384(), u("ea913fdfb6a31ffa73dda5235bf1f95ef5679c56c3d55b5cea679d9a78cf3947c494f439e8768266364e12c5a484a990"), u("881c2af974a88a4b0b7cf36e3dfb0defb8bc6fb95995caea8822166b3548746d77cb1b193517b28e3daa98fc6084b485"), u("87dcd8bb0d6e6e812440e1703c14c9928b5ba7b748399f647fee1f62f16c958d288c9a842afaf7da63484e33312ab297"), u("c9d91e956639622006da2d959522cc1a84b2ef1d04ff42c07f8796ba68ef5685e2e5c9513eb609cf43767426db6b30dc"), u("e7fd1c7d8f77f421e0e8900f14df2a13863e9286026511d81e493825e0296f91c854fbdc827903ac313322aaba8e895e")));
println("random ", len(output(crypto.random_bytes(48))), " ", crypto.bytes_eq(output(crypto.random_bytes(16)), output(crypto.random_bytes(16))));
