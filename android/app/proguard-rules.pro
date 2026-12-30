# Сканер Google создаёт эти классы по имени, и без правила сборка убирает их
# конструкторы как ненужные. Тогда сканер не открывается.
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    <init>();
}
