// expect-error: expected 'to' after conversion source, got 'as'
// expect-error: expected '=' after conversion target, got 'f'
// expect-error: expected a converter def name, got ';'
convert str as bool = f;
convert str to bool f;
convert str to bool = ;
